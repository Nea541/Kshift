import KshiftCore
import KshiftPresentation
import SwiftUI

@MainActor
final class WorkspaceManagementModel: ObservableObject {
    enum FeedbackScope: Equatable {
        case workspace
        case general
        case members
    }

    struct MemberRoleChange: Identifiable, Equatable {
        let member: WorkspaceMemberSummary
        let role: WorkspaceRole

        var id: String { "\(member.userID)-\(role.rawValue)" }
    }

    @Published private(set) var snapshot: WorkspaceSnapshot?
    @Published private(set) var candidates: [WorkspaceMemberCandidate] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isSearchingCandidates = false
    @Published private(set) var isSavingGeneral = false
    @Published private(set) var isMutatingMembers = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var successMessage: String?
    @Published private(set) var feedbackScope: FeedbackScope = .workspace
    @Published var nameDraft = ""
    @Published var colorDraft = ""
    @Published var candidateQuery = "" {
        didSet {
            guard candidateQuery != oldValue else { return }
            selectedCandidateID = nil
            candidates = []
        }
    }
    @Published var selectedCandidateID: String?
    @Published var selectedCandidateRole: WorkspaceRole = .member
    @Published var memberPendingRemoval: WorkspaceMemberSummary?
    @Published var pendingRoleChange: MemberRoleChange?
    @Published private(set) var hasEditedGeneral = false

    let workspaceID: String
    private let workspace: WorkspaceModel

    init(workspace: WorkspaceModel, workspaceID: String? = nil) {
        self.workspace = workspace
        self.workspaceID = workspaceID ?? workspace.currentWorkspaceID ?? ""
    }

    var actorRole: WorkspaceRole? {
        snapshot?.actorRole
    }

    var isLegacyWorkspace: Bool {
        workspace.workspace(withID: workspaceID)?.isLegacyCompatibility ?? false
    }

    var canEditGeneral: Bool {
        guard let snapshot, !isLegacyWorkspace else { return false }
        return snapshot.actorRole == .owner || snapshot.actorRole == .admin
    }

    var canReadMembers: Bool {
        guard let snapshot, !isLegacyWorkspace else { return false }
        return snapshot.actorRole == .owner || snapshot.actorRole == .admin
    }

    var canManageMembers: Bool {
        guard let snapshot, !isLegacyWorkspace else { return false }
        return snapshot.workspace.kind == .team
            && (snapshot.actorRole == .owner || snapshot.actorRole == .admin)
    }

    var isPersonal: Bool {
        snapshot?.workspace.kind == .personal
    }

    var manageableTeamWorkspaces: [Workspace] {
        workspace.workspaces.filter {
            $0.kind == .team && ($0.role == .owner || $0.role == .admin)
        }
    }

    var hasUnsavedGeneralChanges: Bool {
        guard let snapshot else { return false }
        let normalizedName = WorkspaceInputValidation.normalizedName(nameDraft) ?? nameDraft
        let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorDraft) ?? colorDraft
        return normalizedName != snapshot.workspace.name
            || normalizedColor != snapshot.workspace.colorHex
    }

    var selectedCandidateName: String? {
        guard let selectedCandidateID else { return nil }
        return candidates.first(where: { $0.id == selectedCandidateID })?.displayName
    }

    var candidateEmptyMessage: String {
        let query = candidateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return "当前没有可邀请的成员。"
        }
        return "没有匹配“\(query)”的用户。请确认对方已有 Kshift 账号。"
    }

    var addableRoles: [WorkspaceRole] {
        switch actorRole {
        case .owner: WorkspaceRole.allCases
        case .admin: [.member, .guest]
        default: []
        }
    }

    var canSaveGeneral: Bool {
        canEditGeneral && hasUnsavedGeneralChanges && !isSavingGeneral
            && WorkspaceInputValidation.normalizedName(nameDraft) != nil
            && WorkspaceInputValidation.normalizedColorHex(colorDraft) != nil
    }

    func memberName(_ member: WorkspaceMemberSummary) -> String {
        let isSelf = member.userID == workspace.client.actorID
        if member.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || member.displayName == "用户 \(member.userID)" || member.displayName == member.userID {
            return isSelf ? "我" : "用户 · \(member.userID.suffix(8))"
        }
        return isSelf ? "\(member.displayName)（我）" : member.displayName
    }

    func isSoleOwner(_ member: WorkspaceMemberSummary) -> Bool {
        member.role == .owner && snapshot?.members.contains {
            $0.role == .owner && $0.userID != member.userID
        } == false
    }

    func prepareInvitation() {
        selectedCandidateID = nil
        candidateQuery = ""
        selectedCandidateRole = .member
        candidates = []
        feedbackScope = .members
        successMessage = nil
        errorMessage = nil
    }

    func selectableMemberRoles(_ member: WorkspaceMemberSummary) -> [WorkspaceRole] {
        guard canManageMembers, !isSoleOwner(member) else { return [] }
        return switch actorRole {
        case .owner:
            WorkspaceRole.allCases
        case .admin where member.role == .member || member.role == .guest:
            [.member, .guest]
        default:
            []
        }
    }

    func canRemove(_ member: WorkspaceMemberSummary) -> Bool {
        guard canManageMembers, !isSoleOwner(member) else { return false }
        return switch actorRole {
        case .owner:
            true
        case .admin:
            member.role == .member || member.role == .guest
        default:
            false
        }
    }

    func markGeneralEdited() {
        hasEditedGeneral = hasUnsavedGeneralChanges
        if hasEditedGeneral {
            successMessage = nil
        }
    }

    func cancelGeneralEdits() {
        guard let snapshot else { return }
        nameDraft = snapshot.workspace.name
        colorDraft = snapshot.workspace.colorHex
        hasEditedGeneral = false
        errorMessage = nil
        successMessage = nil
        feedbackScope = .workspace
    }

    func selectCandidate(_ candidate: WorkspaceMemberCandidate) {
        selectedCandidateID = candidate.id
        successMessage = nil
    }

    func load(preserveDraft: Bool = false, clearErrorMessage: Bool = true, includeCandidates: Bool = true) async {
        guard !workspaceID.isEmpty else {
            errorMessage = "尚未选择工作区。"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await workspace.loadWorkspaceSnapshot(workspaceID: workspaceID)
            snapshot = loaded
            if !preserveDraft || !hasEditedGeneral {
                nameDraft = loaded.workspace.name
                colorDraft = loaded.workspace.colorHex
                hasEditedGeneral = false
            }
            if clearErrorMessage {
                errorMessage = nil
            }
            successMessage = nil
            if canManageMembers && includeCandidates {
                await loadCandidates()
            }
        } catch {
            if let remote = (error as? KshiftClientError)?.remoteError,
               remote.isPermissionDenied {
                snapshot = nil
            }
            errorMessage = Self.userFacingMessage(for: error)
        }
    }

    private var searchGeneration = 0

    func loadCandidates() async {
        guard canManageMembers else { return }
        searchGeneration += 1
        let generation = searchGeneration
        let query = candidateQuery
        isSearchingCandidates = true
        defer { if generation == searchGeneration { isSearchingCandidates = false } }
        do {
            let loaded = try await workspace.searchWorkspaceMemberCandidates(
                workspaceID: workspaceID,
                query: query,
                limit: 20
            )
            guard !Task.isCancelled, generation == searchGeneration, query == candidateQuery else { return }
            candidates = loaded
            if let selectedCandidateID,
               !loaded.contains(where: { $0.id == selectedCandidateID }) {
                self.selectedCandidateID = nil
            }
        } catch {
            guard !Task.isCancelled, generation == searchGeneration, query == candidateQuery else { return }
            feedbackScope = .members
            errorMessage = Self.userFacingMessage(for: error)
        }
    }

    func saveGeneral() async {
        guard let snapshot, canEditGeneral, !isSavingGeneral else { return }
        feedbackScope = .general
        guard let normalizedName = WorkspaceInputValidation.normalizedName(nameDraft) else {
            errorMessage = "工作区名称去除首尾空格后必须为 1–120 个字符。"
            return
        }
        guard let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorDraft) else {
            errorMessage = "工作区颜色必须是 #RRGGBB，例如 #5E5CE6。"
            return
        }
        let nameChanged = normalizedName != snapshot.workspace.name
        let colorChanged = normalizedColor != snapshot.workspace.colorHex
        guard nameChanged || colorChanged else {
            hasEditedGeneral = false
            successMessage = "没有需要保存的更改。"
            return
        }

        isSavingGeneral = true
        errorMessage = nil
        successMessage = nil
        defer { isSavingGeneral = false }
        do {
            let updated = try await workspace.updateWorkspace(
                workspaceID: workspaceID,
                expectedVersion: snapshot.workspace.version,
                name: nameChanged ? normalizedName : nil,
                colorHex: colorChanged ? normalizedColor : nil
            )
            await reloadSnapshotAfterMutation(replacingWorkspace: updated)
            hasEditedGeneral = false
            successMessage = "工作区设置已更新。"
        } catch {
            await handleCommandError(error)
        }
    }

    func addSelectedCandidate() async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers, !isSearchingCandidates,
              addableRoles.contains(selectedCandidateRole),
              let candidateID = selectedCandidateID,
              let candidate = candidates.first(where: { $0.id == candidateID })
        else { return }
        feedbackScope = .members
        isMutatingMembers = true
        errorMessage = nil
        successMessage = nil
        defer { isMutatingMembers = false }
        do {
            _ = try await workspace.upsertWorkspaceMember(
                workspaceID: workspaceID,
                expectedVersion: snapshot.workspace.version,
                userID: candidateID,
                role: selectedCandidateRole
            )
            await reloadSnapshotAfterMutation()
            selectedCandidateID = nil
            candidateQuery = ""
            await loadCandidates()
            successMessage = "已邀请 \(candidate.displayName) 以\(selectedCandidateRole.title)身份加入工作区。"
        } catch {
            await handleCommandError(error)
        }
    }

    func requestRoleChange(_ member: WorkspaceMemberSummary, to role: WorkspaceRole) {
        guard role != member.role, selectableMemberRoles(member).contains(role) else { return }
        pendingRoleChange = MemberRoleChange(member: member, role: role)
    }

    func confirmRoleChange(_ presentedChange: MemberRoleChange? = nil) async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let change = presentedChange ?? pendingRoleChange,
              selectableMemberRoles(change.member).contains(change.role)
        else { return }
        pendingRoleChange = nil
        feedbackScope = .members
        isMutatingMembers = true
        errorMessage = nil
        successMessage = nil
        defer { isMutatingMembers = false }
        do {
            _ = try await workspace.upsertWorkspaceMember(
                workspaceID: workspaceID,
                expectedVersion: snapshot.workspace.version,
                userID: change.member.userID,
                role: change.role
            )
            await reloadSnapshotAfterMutation()
            successMessage = "\(change.member.displayName) 的角色已更新为\(change.role.title)。"
        } catch {
            await handleCommandError(error)
        }
    }

    func requestRemoval(_ member: WorkspaceMemberSummary) {
        guard canRemove(member) else { return }
        memberPendingRemoval = member
    }

    func confirmRemoval(_ presentedMember: WorkspaceMemberSummary? = nil) async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let member = presentedMember ?? memberPendingRemoval,
              canRemove(member)
        else { return }
        memberPendingRemoval = nil
        feedbackScope = .members
        isMutatingMembers = true
        errorMessage = nil
        successMessage = nil
        defer { isMutatingMembers = false }
        do {
            _ = try await workspace.removeWorkspaceMember(
                workspaceID: workspaceID,
                expectedVersion: snapshot.workspace.version,
                userID: member.userID
            )
            await reloadSnapshotAfterMutation()
            await loadCandidates()
            successMessage = "已将 \(member.displayName) 移出工作区。"
        } catch {
            await handleCommandError(error)
        }
    }

    func retryLoading() async {
        feedbackScope = .workspace
        await load(preserveDraft: hasUnsavedGeneralChanges, clearErrorMessage: true)
        if canManageMembers {
            await loadCandidates()
        }
    }

    private func reloadSnapshotAfterMutation(
        replacingWorkspace: Workspace? = nil
    ) async {
        if let loaded = try? await workspace.loadWorkspaceSnapshot(workspaceID: workspaceID) {
            snapshot = loaded
            nameDraft = loaded.workspace.name
            colorDraft = loaded.workspace.colorHex
            hasEditedGeneral = false
            errorMessage = nil
        } else if let replacingWorkspace {
            if let current = snapshot {
                snapshot = WorkspaceSnapshot(
                    schemaVersion: current.schemaVersion,
                    workspace: replacingWorkspace,
                    actorRole: current.actorRole,
                    users: current.users,
                    members: current.members,
                    generatedAt: current.generatedAt
                )
            }
            nameDraft = replacingWorkspace.name
            colorDraft = replacingWorkspace.colorHex
        }
    }

    private func handleCommandError(_ error: Error) async {
        let message = Self.userFacingMessage(for: error)
        errorMessage = message
        if let remote = (error as? KshiftClientError)?.remoteError,
           remote.isWorkspaceConflict {
            await load(preserveDraft: true, clearErrorMessage: false)
            errorMessage = message
        }
    }

    static func userFacingMessage(for error: Error) -> String {
        guard let clientError = error as? KshiftClientError else {
            return error.localizedDescription
        }
        guard let remote = clientError.remoteError else {
            return clientError.localizedDescription
        }
        if remote.isWorkspaceConflict {
            if let version = remote.currentWorkspaceVersion {
                return "工作区版本冲突（服务端当前版本 \(version)）：内容可能已被其他成员更新，已刷新最新状态，请重试。"
            }
            return "工作区版本冲突：内容可能已被其他成员更新，请刷新后重试。"
        }
        if remote.isPermissionDenied {
            return "权限不足：只有工作区所有者或管理员可以执行此操作。"
        }
        if remote.isUnauthenticated {
            return "登录已失效，请重新认证后重试。"
        }
        if remote.isFailedPrecondition {
            let lower = remote.message.lowercased()
            if lower.contains("owner") || remote.message.contains("所有者") {
                return "操作被拒绝：工作区必须至少保留一名所有者，最后一名所有者不能被移除或降级。"
            }
            if (lower.contains("active") && lower.contains("task"))
                || remote.message.contains("活跃任务") {
                return "无法移除此成员：该成员仍有活跃任务指派，请先重新分配任务。"
            }
            if lower.contains("personal") || remote.message.contains("个人工作区") {
                return "个人工作区不支持添加或移除成员。"
            }
            if lower.contains("target user") || remote.message.contains("目标用户") {
                return "目标用户不在当前工作区或不是可用的活动账号。"
            }
            return "操作被拒绝：\(remote.message)"
        }
        if remote.isInvalidArgument {
            return "输入无效：\(remote.message)"
        }
        return remote.localizedDescription
    }
}

struct WorkspaceManagementView: View {
    private enum Page: String, Identifiable {
        case edit, invite, permissions
        var id: String { rawValue }
    }

    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page: Page?
    @State private var account: WorkspaceMemberSummary?

    @ObservedObject var workspace: WorkspaceModel
    @StateObject private var model: WorkspaceManagementModel
    @State private var rolePickerMember: WorkspaceMemberSummary?
    @State private var isPresentingNewWorkspace = false
    @MobileDismiss private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private let embeddedInTab: Bool

    init(
        workspace: WorkspaceModel,
        workspaceID: String? = nil,
        embeddedInTab: Bool = false
    ) {
        self.workspace = workspace
        self.embeddedInTab = embeddedInTab
        _model = StateObject(
            wrappedValue: WorkspaceManagementModel(
                workspace: workspace,
                workspaceID: workspaceID
            )
        )
    }

    private var minimumHitTarget: CGFloat {
        workspace.platform.platform == .iOS || horizontalSizeClass == .compact ? 44 : 32
    }

    private var colorPreviewHex: String {
        WorkspaceInputValidation.normalizedColorHex(model.colorDraft) ?? "#8E8E93"
    }

    var body: some View {
        presentedContent
            .task { await model.load(includeCandidates: !isCompact) }
            .onChange(of: workspace.currentWorkspaceID) { _, current in
                if !embeddedInTab && current != model.workspaceID { dismiss() }
            }
            .mobileSheet(item: $page) { destination in
                compactPage(destination)
                    .environment(\.horizontalSizeClass, .compact)
                    .environment(\.kshiftAdaptiveLayoutMode, .mobile)
            }
            .mobileAlert("成员账号", isPresented: Binding(
                get: { account != nil }, set: { if !$0 { account = nil } }
            ), presenting: account) { _ in
                MobileActionButton("完成", role: .cancel) {}
            } message: { member in
                Text(verbatim: member.userID)
            }
            .task(id: model.candidateQuery) {
                guard !isCompact, model.canManageMembers else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await model.loadCandidates()
            }
            .mobileAlert(
                "移除成员？",
                isPresented: Binding(
                    get: { model.memberPendingRemoval != nil },
                    set: { if !$0 { model.memberPendingRemoval = nil } }
                ),
                presenting: model.memberPendingRemoval
            ) { member in
                MobileActionButton("移除 \(model.memberName(member))", role: .destructive) {
                    Swift.Task { await model.confirmRemoval(member) }
                }
                MobileActionButton("取消", role: .cancel) {
                    model.memberPendingRemoval = nil
                }
                .accessibilityIdentifier("workspace-cancel-removal")
            } message: { member in
                Text("移除后，\(model.memberName(member)) 将失去此工作区及其中所有项目的访问权限。此操作不可撤销。")
            }
            .mobileAlert(
                "更改角色？",
                isPresented: Binding(
                    get: { model.pendingRoleChange != nil },
                    set: { if !$0 { model.pendingRoleChange = nil } }
                ),
                presenting: model.pendingRoleChange
            ) { change in
                MobileActionButton("改为\(change.role.title)") {
                    Swift.Task { await model.confirmRoleChange(change) }
                }
                MobileActionButton("取消", role: .cancel) {
                    model.pendingRoleChange = nil
                }
                .accessibilityIdentifier("workspace-cancel-role-change")
            } message: { change in
                Text("将 \(model.memberName(change.member)) 的角色从\(change.member.role.title)改为\(change.role.title)？")
            }
            .mobileSheet(isPresented: $isPresentingNewWorkspace) {
                NewWorkspaceSheet(workspace: workspace) { _ in
                    workspace.openUtilityTab(.workspaceManagement)
                }
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
    }

    @ViewBuilder
    private var presentedContent: some View {
        if isCompact && !embeddedInTab {
            MobileUtilityPage(
                title: "管理工作区", isMac: workspace.platform.platform == .macOS,
                trailing: MobileBarAction(title: "完成", identifier: "workspace-management-close") { dismiss() }
            ) {
                compactManagement
            }
            .presentationDetents([.large])
        } else if embeddedInTab {
            Group {
                if isCompact { compactManagement } else { managementForm }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("workspace-management-tab-content")
        } else {
            NavigationStack {
                managementForm
                    .navigationTitle("管理工作区")
                    .toolbar { closeToolbar }
            }
            .frame(
                minWidth: horizontalSizeClass == .regular ? 560 : nil,
                minHeight: horizontalSizeClass == .regular ? 580 : nil
            )
            .presentationSizing(.fitted)
            .presentationDetents([.large])
        }
    }

    private var managementForm: some View {
        Form {
            if let snapshot = model.snapshot {
                feedbackSection(for: .workspace)

                if !model.canEditGeneral {
                    Section {
                        Label("只读", systemImage: "lock.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("workspace-readonly-banner")
                    }
                }

                generalSection(snapshot)
                feedbackSection(for: .general)
                membersSection(snapshot)
                feedbackSection(for: .members)
                permissionsSection(snapshot)
            } else {
                loadState
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var loadState: some View {
        if model.isLoading {
            Section {
                ProgressView("正在加载工作区…")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else {
            Section {
                ContentUnavailableView {
                    Label("无法加载工作区", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(model.errorMessage ?? "工作区信息暂不可用。")
                } actions: {
                    Button("重新加载") {
                        Swift.Task { await model.retryLoading() }
                    }
                    .frame(minHeight: minimumHitTarget)
                    .accessibilityIdentifier("workspace-management-retry")
                }
            }
        }
    }

    // MARK: - Compact management

    private var isCompact: Bool {
        horizontalSizeClass == .compact || adaptiveLayoutMode == .mobile
    }

    private var compactManagement: some View {
        Form {
            if let snapshot = model.snapshot {
                Section {
                    let identityLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 8))
                    identityLayout {
                        MobileWorkspaceIdentity(workspace: snapshot.workspace, role: snapshot.actorRole)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if model.canEditGeneral {
                            Button {
                                model.cancelGeneralEdits()
                                page = .edit
                            } label: {
                                Text("编辑")
                                    .fixedSize()
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("编辑工作区")
                            .accessibilityIdentifier("workspace-edit-general")
                        }
                    }
                    .padding(.vertical, 6)
                }
                feedbackSection(for: .workspace)
                feedbackSection(for: .general)

                if model.isPersonal {
                    personalActions
                } else if model.canReadMembers {
                    compactMembers(snapshot)
                    feedbackSection(for: .members)
                } else {
                    Section {
                        Label("只读", systemImage: "lock")
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("workspace-readonly-banner")
                        Text("仅所有者和管理员可查看成员。")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("workspace-members-restricted")
                    }
                }
                Section {
                    utilityLink("角色与权限", icon: "person.badge.key", id: "workspace-open-permissions") {
                        page = .permissions
                    }
                }
            } else {
                loadState
            }
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("mobile-workspace-management")
    }

    private var personalActions: some View {
        Section {
            if let team = model.manageableTeamWorkspaces.first {
                if model.manageableTeamWorkspaces.count == 1 {
                    utilityLink("打开 \(team.name) 并邀请成员", icon: "person.2", id: "workspace-personal-open-team") {
                        openTeamWorkspaceForMembership(team)
                    }
                } else {
                    MobileMenu("选择团队") {
                        ForEach(model.manageableTeamWorkspaces) { item in
                            MobileActionButton(item.name) { openTeamWorkspaceForMembership(item) }
                        }
                    } label: {
                        Label("选择团队并邀请成员", systemImage: "person.2")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("workspace-personal-open-team-menu")
                }
            }
            newTeamWorkspaceButton
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
        } header: {
            Text("团队协作")
        } footer: {
            Text("个人空间仅你本人使用。团队成员无法查看这里的项目。")
                .accessibilityIdentifier("workspace-personal-members-message")
        }
    }

    private func utilityLink(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func compactMembers(_ snapshot: WorkspaceSnapshot) -> some View {
        let members = snapshot.memberSummaries
        return Section {
            if members.isEmpty {
                Text("当前工作区没有成员。").foregroundStyle(.secondary)
            }
            ForEach(members) { member in
                compactMember(member)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
            if model.canManageMembers {
                Button {
                    model.prepareInvitation()
                    page = .invite
                } label: {
                    Label("邀请成员", systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(model.isMutatingMembers)
                .accessibilityIdentifier("workspace-open-invitation")
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
        } header: {
            Text("成员 · \(members.count)")
                .accessibilityIdentifier("workspace-members-list")
        }
    }

    @ViewBuilder
    private func compactMember(_ member: WorkspaceMemberSummary) -> some View {
        let roles = model.selectableMemberRoles(member)
        let name = model.memberName(member)
        let canChange = !roles.isEmpty || model.canRemove(member)
        let locked = model.isSoleOwner(member)
        let row = HStack(spacing: 12) {
            Image(systemName: member.userID == workspace.client.actorID ? "person.crop.circle.fill" : "person.crop.circle")
                .font(.title)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 12) {
                        Text(name).fixedSize()
                        Spacer(minLength: 4)
                        Text(member.role.title).foregroundStyle(.secondary).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).fixedSize(horizontal: false, vertical: true)
                    Text(member.role.title).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            Image(systemName: canChange ? "ellipsis" : "lock")
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        if canChange {
            MobileMenu("成员操作") {
                MobileActionButton("查看账号", systemImage: "person.text.rectangle") { account = member }
                    .accessibilityIdentifier("workspace-member-account-\(member.userID)")
                if !roles.isEmpty {
                    Section("更改角色") {
                        ForEach(roles) { role in
                            MobileActionButton {
                                model.requestRoleChange(member, to: role)
                            } label: {
                                Label(role.title, systemImage: role == member.role ? "checkmark" : role.symbol)
                            }
                            .disabled(role == member.role)
                            .accessibilityIdentifier("workspace-member-role-option-\(member.userID)-\(role.rawValue)")
                        }
                    }
                }
                if model.canRemove(member) {
                    Divider()
                    MobileActionButton("移除成员…", systemImage: "person.badge.minus", role: .destructive) {
                        model.requestRemoval(member)
                    }
                    .accessibilityIdentifier("workspace-member-remove-\(member.userID)")
                }
            } label: {
                row
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(name)，成员操作")
                    .accessibilityValue(member.role.title)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(model.isMutatingMembers)
            .accessibilityLabel("\(name)，成员操作")
            .accessibilityValue(member.role.title)
            .accessibilityIdentifier("workspace-member-role-\(member.userID)")
        } else {
            Button { account = member } label: { row }
                .buttonStyle(.plain)
                .accessibilityHint("查看成员账号")
                .accessibilityLabel("\(name)，\(member.role.title)")
                .accessibilityValue(locked ? "唯一所有者，无法更改或移除" : "不可修改")
                .accessibilityIdentifier("workspace-member-locked-\(member.userID)")
        }
    }

    @ViewBuilder
    private func compactPage(_ destination: Page) -> some View {
        switch destination {
        case .edit:
            MobileUtilityPage(
                title: "编辑工作区", isMac: workspace.platform.platform == .macOS,
                leading: MobileBarAction(
                    title: "取消", identifier: "workspace-cancel-general", disabled: model.isSavingGeneral
                ) {
                    model.cancelGeneralEdits()
                    page = nil
                },
                trailing: MobileBarAction(
                    title: model.isSavingGeneral ? "保存中" : "保存", identifier: "workspace-save-general",
                    disabled: !model.canSaveGeneral
                ) {
                    Swift.Task {
                        await model.saveGeneral()
                        if model.errorMessage == nil && !model.hasUnsavedGeneralChanges { page = nil }
                    }
                }
            ) {
                Form {
                    MobileWorkspaceFields(name: $model.nameDraft, color: $model.colorDraft)
                        .onChange(of: model.nameDraft) { _, _ in model.markGeneralEdited() }
                        .onChange(of: model.colorDraft) { _, _ in model.markGeneralEdited() }
                        .disabled(!model.canEditGeneral || model.isSavingGeneral)
                    feedbackSection(for: .general)
                }
                .formStyle(.grouped)
            }
            .interactiveDismissDisabled(model.hasUnsavedGeneralChanges || model.isSavingGeneral)
        case .invite:
            MobileUtilityPage(
                title: "邀请成员", isMac: workspace.platform.platform == .macOS,
                leading: MobileBarAction(
                    title: "取消", identifier: "workspace-invitation-close", disabled: model.isMutatingMembers
                ) { page = nil },
                trailing: MobileBarAction(
                    title: model.isMutatingMembers ? "邀请中" : "邀请", identifier: "workspace-member-add",
                    disabled: model.selectedCandidateID == nil || model.isSearchingCandidates
                        || model.isMutatingMembers || !model.canManageMembers
                ) {
                    Swift.Task {
                        await model.addSelectedCandidate()
                        if model.successMessage != nil { page = nil }
                    }
                }
            ) {
                Form {
                    if model.canManageMembers { inviteMembersSection }
                    feedbackSection(for: .members)
                }
                .formStyle(.grouped)
                .scrollDismissesKeyboard(.interactively)
                .task(id: model.candidateQuery) {
                    if !model.candidateQuery.isEmpty {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    guard !Task.isCancelled else { return }
                    await model.loadCandidates()
                }
            }
            .interactiveDismissDisabled(model.isMutatingMembers)
        case .permissions:
            MobileUtilityPage(
                title: "角色与权限", isMac: workspace.platform.platform == .macOS,
                trailing: MobileBarAction(title: "完成", identifier: "workspace-permissions-close") { page = nil }
            ) {
                Form {
                    if let snapshot = model.snapshot {
                        compactPermissions(snapshot)
                    }
                }
                .formStyle(.grouped)
            }
        }
    }

    @ViewBuilder
    private func compactPermissions(_ snapshot: WorkspaceSnapshot) -> some View {
        Section("我的工作区角色") {
            roleDescription(snapshot.actorRole)
        }
        Section {
            if workspace.projects.isEmpty {
                Text("当前工作区没有项目。").foregroundStyle(.secondary)
            } else {
                ForEach(workspace.projects) { project in
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(project.name).fixedSize()
                            Spacer(minLength: 8)
                            Text(project.role?.title ?? "未加入项目").fixedSize().foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.name).fixedSize(horizontal: false, vertical: true)
                            Text(project.role?.title ?? "未加入项目").foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("我的项目权限")
                .accessibilityIdentifier("workspace-permissions-matrix")
        } footer: {
            if !model.isPersonal {
                Text("工作区角色决定你能管理哪些设置。每个项目单独分配查看和编辑权限。")
            }
        }
        if model.canReadMembers && !model.isPersonal {
            Section("其他工作区角色") {
                ForEach(WorkspaceRole.allCases.filter { $0 != snapshot.actorRole }) { role in
                    roleDescription(role)
                }
            }
        }
    }

    private func roleDescription(_ role: WorkspaceRole) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(role.title, systemImage: role.symbol)
                .font(.headline)
            Text(model.isPersonal ? "仅本人可访问和管理个人项目。" : Self.roleCapabilitySummary(role))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func feedbackSection(for scope: WorkspaceManagementModel.FeedbackScope) -> some View {
        if model.feedbackScope == scope {
            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("workspace-management-error")
                    if error.remoteConflict {
                        Button("刷新最新状态") {
                            Swift.Task { await model.retryLoading() }
                        }
                        .frame(minHeight: minimumHitTarget)
                        .accessibilityIdentifier("workspace-management-refresh")
                    }
                }
            } else if let success = model.successMessage {
                Section {
                    Label(success, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("workspace-management-success")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var closeToolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .padding(.vertical, 2)
                    .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
            }
            .controlSize(.large)
            .accessibilityIdentifier("workspace-management-close")
        }
    }

    @ViewBuilder
    private func generalSection(_ snapshot: WorkspaceSnapshot) -> some View {
        Section("通用") {
            if model.canEditGeneral {
                LabeledContent("名称") {
                    TextField("输入工作区名称", text: $model.nameDraft)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 220, maxWidth: 340)
                        .onChange(of: model.nameDraft) { _, _ in model.markGeneralEdited() }
                        .onSubmit { Swift.Task { await model.saveGeneral() } }
                        .accessibilityLabel("工作区名称")
                        .accessibilityIdentifier("workspace-name-field")
                }

                LabeledContent("标识颜色") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: colorPreviewHex))
                            .frame(width: 16, height: 16)
                            .accessibilityHidden(true)

                        Picker("工作区标识颜色", selection: $model.colorDraft) {
                            ForEach(WorkspaceColorOption.options(including: model.colorDraft)) { option in
                                Text(option.title).tag(option.hex)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .onChange(of: model.colorDraft) { _, _ in model.markGeneralEdited() }
                        .accessibilityLabel("工作区颜色")
                        .accessibilityValue(model.colorDraft)
                        .accessibilityIdentifier("workspace-color-picker")
                    }
                }
            } else {
                LabeledContent("名称", value: snapshot.workspace.name)
                LabeledContent("标识颜色", value: snapshot.workspace.colorHex)
            }

            LabeledContent("类型", value: snapshot.workspace.kind.title)
            LabeledContent("当前角色", value: snapshot.actorRole.title)

            if model.canEditGeneral {
                HStack(spacing: 10) {
                    Button {
                        Swift.Task { await model.saveGeneral() }
                    } label: {
                        if model.isSavingGeneral {
                            ProgressView()
                                .controlSize(.small)
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        } else {
                            Label("保存更改", systemImage: "checkmark")
                                .frame(minHeight: minimumHitTarget)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(
                        model.hasUnsavedGeneralChanges || model.isSavingGeneral
                            ? Color.accentColor
                            : Color.secondary
                    )
                    .disabled(!model.hasUnsavedGeneralChanges || model.isSavingGeneral)
                    .accessibilityIdentifier("workspace-save-general")

                    Button {
                        model.cancelGeneralEdits()
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                            .frame(minHeight: minimumHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.hasUnsavedGeneralChanges || model.isSavingGeneral)
                    .accessibilityIdentifier("workspace-cancel-general")
                }
            }
        }
    }

    @ViewBuilder
    private func membersSection(_ snapshot: WorkspaceSnapshot) -> some View {
        Section("成员") {
            VStack(alignment: .leading, spacing: 10) {
                if model.isPersonal {
                    Label("个人空间仅你本人使用", systemImage: "person.crop.circle")
                        .font(.callout.weight(.semibold))
                        .accessibilityIdentifier("workspace-personal-members-message")

                    Text("邀请成员需要使用团队工作区；个人空间不会被自动共享。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let team = model.manageableTeamWorkspaces.first {
                        Button {
                            openTeamWorkspaceForMembership(team)
                        } label: {
                            Label("打开 \(team.name) 并邀请成员", systemImage: "person.2")
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: minimumHitTarget,
                                    alignment: .leading
                                )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                        .accessibilityIdentifier("workspace-personal-open-team")

                        if model.manageableTeamWorkspaces.count > 1 {
                            Menu {
                                ForEach(Array(model.manageableTeamWorkspaces.dropFirst())) { other in
                                    Button("打开 \(other.name)") {
                                        openTeamWorkspaceForMembership(other)
                                    }
                                }
                            } label: {
                                Label("其他可管理的团队工作区", systemImage: "chevron.up.chevron.down")
                                    .frame(minHeight: minimumHitTarget, alignment: .leading)
                            }
                            .accessibilityIdentifier("workspace-personal-open-team-menu")
                        }

                        newTeamWorkspaceButton
                            .buttonStyle(.bordered)
                    } else {
                        newTeamWorkspaceButton
                            .buttonStyle(.borderedProminent)
                            .tint(.accentColor)
                    }
                } else if !model.canReadMembers {
                    Label("仅所有者/管理员可查看成员", systemImage: "lock.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workspace-members-restricted")
                } else if snapshot.memberSummaries.isEmpty {
                    Text("当前工作区没有成员。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.memberSummaries) { member in
                        memberRow(member)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-members-list")
        }

        if model.canManageMembers {
            inviteMembersSection
        }
    }

    private var newTeamWorkspaceButton: some View {
        Button {
            isPresentingNewWorkspace = true
        } label: {
            Label("新建团队工作区…", systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: minimumHitTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("workspace-personal-create-team")
    }

    private func openTeamWorkspaceForMembership(_ team: Workspace) {
        Swift.Task {
            await workspace.switchWorkspaceForManagement(team.id)
        }
    }

    @ViewBuilder
    private var inviteMembersSection: some View {
        Section {
            Group {
                if isCompact {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("搜索姓名或账号", text: $model.candidateQuery)
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .frame(minHeight: 44)
                            .accessibilityLabel("搜索成员")
                            .accessibilityIdentifier("workspace-member-search")
                    }
                } else {
                    TextField("搜索姓名或账号", text: $model.candidateQuery)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("搜索成员")
                        .accessibilityIdentifier("workspace-member-search")
                }
            }
            .onSubmit { Swift.Task { await model.loadCandidates() } }
            .disabled(model.isMutatingMembers)

            if model.isSearchingCandidates {
                ProgressView("正在搜索成员…")
                    .controlSize(.small)
            } else if model.candidates.isEmpty {
                Text(model.candidateEmptyMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("workspace-member-candidates-empty")
            } else {
                ForEach(model.candidates) { candidate in
                    Button {
                        model.selectCandidate(candidate)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle")
                                .foregroundStyle(.secondary)
                            Text(candidate.displayName)
                            Spacer()
                            if model.selectedCandidateID == candidate.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(
                            maxWidth: .infinity,
                            minHeight: minimumHitTarget,
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isMutatingMembers)
                    .accessibilityLabel("选择成员 \(candidate.displayName)")
                    .accessibilityValue(
                        model.selectedCandidateID == candidate.id ? "已选择" : "未选择"
                    )
                    .accessibilityIdentifier("workspace-member-candidate-\(candidate.id)")
                }
            }

            if !model.addableRoles.isEmpty {
                MobilePicker("邀请角色", selection: $model.selectedCandidateRole) {
                    ForEach(model.addableRoles) { role in
                        Text(role.title).tag(role)
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: minimumHitTarget)
                .disabled(model.isMutatingMembers)
                .accessibilityLabel("邀请成员角色")
                .accessibilityValue(model.selectedCandidateRole.title)
                .accessibilityIdentifier("workspace-member-add-role")

                if let selectedName = model.selectedCandidateName {
                    Label("将邀请 \(selectedName) 加入", systemImage: "person.badge.plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workspace-member-selected-summary")
                } else if !model.candidates.isEmpty {
                    Text("请选择一位成员，再点击邀请。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workspace-member-selection-hint")
                }

                if !isCompact {
                    Button {
                        Swift.Task { await model.addSelectedCandidate() }
                    } label: {
                        if model.isMutatingMembers {
                            ProgressView()
                                .controlSize(.small)
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        } else {
                            Label(
                                model.selectedCandidateName.map { "邀请 \($0) 加入" } ?? "邀请成员",
                                systemImage: "person.badge.plus"
                            )
                            .frame(minHeight: minimumHitTarget)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(
                        model.selectedCandidateID == nil
                            ? Color.secondary
                            : Color.accentColor
                    )
                    .disabled(model.selectedCandidateID == nil || model.isMutatingMembers)
                    .accessibilityIdentifier("workspace-member-add")
                }
            }
        } header: {
            if !isCompact { Text("邀请成员") }
        } footer: {
            Text("选择已有 Kshift 账号和角色。邀请成功后，对方将立即加入工作区。")
        }
    }

    @ViewBuilder
    private func memberRow(_ member: WorkspaceMemberSummary) -> some View {
        let roles = model.selectableMemberRoles(member)
        HStack(spacing: 10) {
            Image(systemName: member.role.symbol)
                .frame(width: 20, height: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(member.displayName)
                .font(.callout.weight(.semibold))
                .lineLimit(1)

            Spacer(minLength: 8)

            if !roles.isEmpty {
                Button {
                    rolePickerMember = member
                } label: {
                    HStack(spacing: 4) {
                        Text(member.role.title)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(member.displayName) 的角色")
                .accessibilityValue(member.role.title)
                .accessibilityIdentifier("workspace-member-role-\(member.userID)")
                .popover(
                    isPresented: Binding(
                        get: { rolePickerMember?.id == member.id },
                        set: { if !$0 { rolePickerMember = nil } }
                    ),
                    arrowEdge: .bottom
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("更改角色")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                        ForEach(roles) { role in
                            roleOptionButton(member: member, role: role)
                        }
                    }
                    .padding(6)
                    .frame(width: 204)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("workspace-member-role-menu-\(member.userID)")
                }
            } else if model.canReadMembers {
                HStack(spacing: 6) {
                    Text(member.role.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(member.displayName)，\(member.role.title)，不可修改")
            }

            if model.canRemove(member) {
                Button(role: .destructive) {
                    model.requestRemoval(member)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: minimumHitTarget, height: minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .accessibilityLabel("移除 \(member.displayName)")
                .accessibilityIdentifier("workspace-member-remove-\(member.userID)")
            }
        }
        .frame(minHeight: max(44, minimumHitTarget))
    }

    @ViewBuilder
    private func roleOptionButton(
        member: WorkspaceMemberSummary,
        role: WorkspaceRole
    ) -> some View {
        Button {
            rolePickerMember = nil
            model.requestRoleChange(member, to: role)
        } label: {
            HStack(spacing: 8) {
                Text(role.title)
                Spacer(minLength: 12)
                if role == member.role {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 180, alignment: .leading)
            .frame(minHeight: minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(member.displayName) 的角色改为\(role.title)")
        .accessibilityValue(role == member.role ? "当前角色" : "可切换")
        .accessibilityIdentifier(
            "workspace-member-role-option-\(member.userID)-\(role.rawValue)"
        )
    }

    @ViewBuilder
    private func permissionsSection(_ snapshot: WorkspaceSnapshot) -> some View {
        Section("权限") {
            VStack(alignment: .leading, spacing: 12) {
                Text("当前角色：\(snapshot.actorRole.title)")
                    .font(.callout.weight(.semibold))

                ForEach(WorkspaceRole.allCases) { role in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: role.symbol)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(role.title)
                                .font(.callout.weight(.medium))
                            Text(Self.roleCapabilitySummary(role))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(role.title)：\(Self.roleCapabilitySummary(role))")
                }

                Divider()

                Text("项目角色摘要")
                    .font(.callout.weight(.semibold))
                if workspace.projects.isEmpty {
                    Text("当前工作区没有项目。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(workspace.projects) { project in
                        LabeledContent(project.name, value: project.role?.title ?? "未加入项目")
                            .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(project.name)：\(project.role?.title ?? "未加入项目")")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-permissions-matrix")
        }
    }

    private static func roleCapabilitySummary(_ role: WorkspaceRole) -> String {
        switch role {
        case .owner:
            "管理工作区设置与全部成员角色；创建和管理项目；可读取成员目录。"
        case .admin:
            "修改工作区名称和颜色；管理成员与访客；创建和管理项目；不可修改所有者或其他管理员。"
        case .member:
            "只读查看工作区元数据；仅访问已加入项目并按项目角色操作。"
        case .guest:
            "只读查看工作区元数据；仅访问已加入项目，项目角色只能为查看者或编辑者。"
        }
    }
}

private extension String {
    var remoteConflict: Bool {
        contains("版本冲突")
    }
}
