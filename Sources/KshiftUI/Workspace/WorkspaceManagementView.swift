import KshiftCore
import SwiftUI

@MainActor
final class WorkspaceManagementModel: ObservableObject {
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
    @Published var nameDraft = ""
    @Published var colorDraft = ""
    @Published var candidateQuery = ""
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

    var addableRoles: [WorkspaceRole] {
        switch actorRole {
        case .owner: WorkspaceRole.allCases
        case .admin: [.member, .guest]
        default: []
        }
    }

    func selectableMemberRoles(_ member: WorkspaceMemberSummary) -> [WorkspaceRole] {
        switch actorRole {
        case .owner:
            WorkspaceRole.allCases
        case .admin where member.role == .member || member.role == .guest:
            [.member, .guest]
        default:
            []
        }
    }

    func canRemove(_ member: WorkspaceMemberSummary) -> Bool {
        switch actorRole {
        case .owner:
            true
        case .admin:
            member.role == .member || member.role == .guest
        default:
            false
        }
    }

    func markGeneralEdited() {
        hasEditedGeneral = true
        successMessage = nil
    }

    func selectCandidate(_ candidate: WorkspaceMemberCandidate) {
        selectedCandidateID = candidate.id
        successMessage = nil
    }

    func load(preserveDraft: Bool = false, clearErrorMessage: Bool = true) async {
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
            if canManageMembers {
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

    func loadCandidates() async {
        guard canManageMembers, !isSearchingCandidates else { return }
        isSearchingCandidates = true
        defer { isSearchingCandidates = false }
        do {
            let loaded = try await workspace.searchWorkspaceMemberCandidates(
                workspaceID: workspaceID,
                query: candidateQuery,
                limit: 20
            )
            candidates = loaded
            if let selectedCandidateID,
               !loaded.contains(where: { $0.id == selectedCandidateID }) {
                self.selectedCandidateID = nil
            }
        } catch {
            errorMessage = Self.userFacingMessage(for: error)
        }
    }

    func saveGeneral() async {
        guard let snapshot, canEditGeneral, !isSavingGeneral else { return }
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
              !isMutatingMembers,
              let candidateID = selectedCandidateID,
              let candidate = candidates.first(where: { $0.id == candidateID })
        else { return }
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
        guard role != member.role else { return }
        pendingRoleChange = MemberRoleChange(member: member, role: role)
    }

    func confirmRoleChange(_ presentedChange: MemberRoleChange? = nil) async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let change = presentedChange ?? pendingRoleChange
        else { return }
        pendingRoleChange = nil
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
        memberPendingRemoval = member
    }

    func confirmRemoval(_ presentedMember: WorkspaceMemberSummary? = nil) async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let member = presentedMember ?? memberPendingRemoval
        else { return }
        memberPendingRemoval = nil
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
        await load()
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
    @ObservedObject var workspace: WorkspaceModel
    @StateObject private var model: WorkspaceManagementModel
    @State private var rolePickerMember: WorkspaceMemberSummary?
    @State private var isPresentingAddRolePicker = false
    @Environment(\.dismiss) private var dismiss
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
        workspace.platform.platform == .iOS ? 44 : 32
    }

    var body: some View {
        presentedContent
            .task { await model.load() }
            .task(id: model.candidateQuery) {
                guard model.canManageMembers else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await model.loadCandidates()
            }
            .confirmationDialog(
                "移除成员？",
                isPresented: Binding(
                    get: { model.memberPendingRemoval != nil },
                    set: { if !$0 { model.memberPendingRemoval = nil } }
                ),
                presenting: model.memberPendingRemoval
            ) { member in
                Button("移除 \(member.displayName)", role: .destructive) {
                    Swift.Task { await model.confirmRemoval(member) }
                }
                Button("取消", role: .cancel) {
                    model.memberPendingRemoval = nil
                }
            } message: { member in
                Text("将 \(member.displayName) 移出当前工作区，并移除其在工作区内所有项目的成员关系。此操作不可撤销。")
            }
            .confirmationDialog(
                "更改角色？",
                isPresented: Binding(
                    get: { model.pendingRoleChange != nil },
                    set: { if !$0 { model.pendingRoleChange = nil } }
                ),
                presenting: model.pendingRoleChange
            ) { change in
                Button("改为\(change.role.title)") {
                    Swift.Task { await model.confirmRoleChange(change) }
                }
                Button("取消", role: .cancel) {
                    model.pendingRoleChange = nil
                }
            } message: { change in
                Text("将 \(change.member.displayName) 的角色从\(change.member.role.title)改为\(change.role.title)？")
            }
    }

    @ViewBuilder
    private var presentedContent: some View {
        if embeddedInTab {
            managementForm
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
                if !model.canEditGeneral {
                    Section {
                        Label("只读", systemImage: "lock.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("workspace-readonly-banner")
                    }
                }
                generalSection(snapshot)
                membersSection(snapshot)
                permissionsSection(snapshot)
            } else if model.isLoading {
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

            if let error = model.errorMessage, model.snapshot != nil {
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
            }

            if let success = model.successMessage {
                Section {
                    Label(success, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("workspace-management-success")
                }
            }
        }
        .formStyle(.grouped)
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
                TextField("名称", text: $model.nameDraft)
                    .onChange(of: model.nameDraft) { _, _ in model.markGeneralEdited() }
                    .accessibilityLabel("工作区名称")
                    .accessibilityIdentifier("workspace-name-field")

                LabeledContent("颜色") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: model.colorDraft))
                            .frame(width: 16, height: 16)
                            .accessibilityHidden(true)
                        TextField("", text: $model.colorDraft)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                            .onChange(of: model.colorDraft) { _, _ in model.markGeneralEdited() }
                            .help("使用 #RRGGBB 格式")
                            .accessibilityLabel("工作区颜色")
                            .accessibilityValue(model.colorDraft)
                            .accessibilityIdentifier("workspace-color-picker")
                    }
                }
            } else {
                LabeledContent("名称", value: snapshot.workspace.name)
                LabeledContent("颜色", value: snapshot.workspace.colorHex)
            }

            LabeledContent("类型", value: snapshot.workspace.kind.title)
            LabeledContent("当前角色", value: snapshot.actorRole.title)

            if model.canEditGeneral, model.hasEditedGeneral {
                Button {
                    Swift.Task { await model.saveGeneral() }
                } label: {
                    if model.isSavingGeneral {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("保存更改", systemImage: "checkmark")
                    }
                }
                .frame(minHeight: minimumHitTarget)
                .disabled(model.isSavingGeneral)
                .accessibilityIdentifier("workspace-save-general")
            }
        }
    }

    @ViewBuilder
    private func membersSection(_ snapshot: WorkspaceSnapshot) -> some View {
        Section("成员") {
            VStack(alignment: .leading, spacing: 4) {
                if model.isPersonal {
                    Label("个人工作区不支持添加成员", systemImage: "person.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workspace-personal-members-message")
                } else if !model.canReadMembers {
                    Label("仅所有者/管理员可查看成员", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workspace-members-restricted")
                } else {
                    if snapshot.memberSummaries.isEmpty {
                        Text("当前工作区没有成员。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.memberSummaries) { member in
                            memberRow(member)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-members-list")
        }

        if model.canManageMembers {
            Section("邀请成员") {
                TextField("搜索已有账号", text: $model.candidateQuery)
                    .accessibilityLabel("搜索成员")
                    .accessibilityIdentifier("workspace-member-search")

                if model.isSearchingCandidates {
                    ProgressView("正在搜索成员…")
                        .controlSize(.small)
                } else if model.candidates.isEmpty {
                    Text("没有可邀请的匹配用户。")
                        .foregroundStyle(.secondary)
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
                            .frame(maxWidth: .infinity, minHeight: minimumHitTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("选择成员 \(candidate.displayName)")
                        .accessibilityValue(
                            model.selectedCandidateID == candidate.id ? "已选择" : "未选择"
                        )
                        .accessibilityIdentifier("workspace-member-candidate-\(candidate.id)")
                    }
                }

                if !model.addableRoles.isEmpty {
                    Button {
                        isPresentingAddRolePicker = true
                    } label: {
                        HStack(spacing: 8) {
                            Text("邀请角色")
                            Spacer(minLength: 8)
                            Text(model.selectedCandidateRole.title)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: minimumHitTarget, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("邀请成员角色")
                    .accessibilityValue(model.selectedCandidateRole.title)
                    .accessibilityIdentifier("workspace-member-add-role")
                    .popover(isPresented: $isPresentingAddRolePicker, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("邀请成员角色")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.top, 4)
                            ForEach(model.addableRoles) { role in
                                addRoleOptionButton(role)
                            }
                        }
                        .padding(6)
                        .frame(width: 190)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("workspace-member-add-role-menu")
                    }

                    Button {
                        Swift.Task { await model.addSelectedCandidate() }
                    } label: {
                        Label("邀请加入", systemImage: "person.badge.plus")
                            .frame(maxWidth: .infinity, minHeight: minimumHitTarget, alignment: .leading)
                    }
                    .disabled(model.selectedCandidateID == nil || model.isMutatingMembers)
                    .accessibilityIdentifier("workspace-member-add")
                }
            }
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

            VStack(alignment: .leading, spacing: 2) {
                Text(member.displayName)
                    .font(.callout.weight(.semibold))
                Text(member.role.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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
                Label("不可修改", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
    private func addRoleOptionButton(_ role: WorkspaceRole) -> some View {
        Button {
            model.selectedCandidateRole = role
            isPresentingAddRolePicker = false
        } label: {
            HStack(spacing: 8) {
                Text(role.title)
                Spacer(minLength: 12)
                if role == model.selectedCandidateRole {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 168, alignment: .leading)
            .frame(minHeight: minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加为\(role.title)")
        .accessibilityValue(role == model.selectedCandidateRole ? "已选择" : "可选择")
        .accessibilityIdentifier("workspace-member-add-role-option-\(role.rawValue)")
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
                        HStack {
                            Text(project.name)
                                .font(.callout)
                            Spacer()
                            Text(project.role?.title ?? "未加入项目")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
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
