import KshiftCore
import SwiftUI

@MainActor
final class WorkspaceManagementModel: ObservableObject {
    enum FeedbackScope: Equatable {
        case workspace
        case general
        case members
    }

    enum GeneralField: Hashable {
        case name
        case color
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
    @Published var candidateQuery = ""
    @Published var selectedCandidateID: String?
    @Published var selectedCandidateRole: WorkspaceRole = .member
    @Published var memberPendingRemoval: WorkspaceMemberSummary?
    @Published var pendingRoleChange: MemberRoleChange?
    @Published private(set) var hasEditedGeneral = false
    private var queuedGeneralFields: [GeneralField] = []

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

    var canRetryGeneralSave: Bool {
        guard let snapshot, canEditGeneral, hasUnsavedGeneralChanges else { return false }
        let normalizedName = WorkspaceInputValidation.normalizedName(nameDraft)
        let nameChanged = (normalizedName ?? nameDraft) != snapshot.workspace.name
        if nameChanged, normalizedName == nil { return false }
        let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorDraft)
        let colorChanged = (normalizedColor ?? colorDraft) != snapshot.workspace.colorHex
        if colorChanged, normalizedColor == nil { return false }
        return true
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
        hasEditedGeneral = hasUnsavedGeneralChanges
        if hasEditedGeneral {
            successMessage = nil
        }
    }

    func selectCandidate(_ candidate: WorkspaceMemberCandidate) {
        selectedCandidateID = candidate.id
        successMessage = nil
    }

    func resetInviteComposer() {
        candidateQuery = ""
        selectedCandidateID = nil
        selectedCandidateRole = .member
        if feedbackScope == .members {
            errorMessage = nil
        }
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
            feedbackScope = .members
            errorMessage = Self.userFacingMessage(for: error)
        }
    }

    func saveGeneralName() async {
        guard canEditGeneral else { return }
        await enqueueGeneralSave([.name])
    }

    func saveGeneralColor() async {
        guard canEditGeneral else { return }
        await enqueueGeneralSave([.color])
    }

    func saveGeneral() async {
        guard canEditGeneral else { return }
        await enqueueGeneralSave([.name, .color])
    }

    private func enqueueGeneralSave(_ fields: [GeneralField]) async {
        for field in fields where !queuedGeneralFields.contains(field) {
            queuedGeneralFields.append(field)
        }
        guard !isSavingGeneral else { return }

        isSavingGeneral = true
        feedbackScope = .general
        defer { isSavingGeneral = false }

        while !queuedGeneralFields.isEmpty {
            let field = queuedGeneralFields.removeFirst()
            guard let snapshot else { return }

            switch field {
            case .name:
                guard let normalizedName = WorkspaceInputValidation.normalizedName(nameDraft) else {
                    if nameDraft != snapshot.workspace.name {
                        errorMessage = "工作区名称去除首尾空格后必须为 1–120 个字符。"
                        successMessage = nil
                        hasEditedGeneral = hasUnsavedGeneralChanges
                    }
                    continue
                }
                guard normalizedName != snapshot.workspace.name else {
                    hasEditedGeneral = hasUnsavedGeneralChanges
                    continue
                }

                let submittedName = nameDraft
                errorMessage = nil
                successMessage = nil
                do {
                    let updated = try await workspace.updateWorkspace(
                        workspaceID: workspaceID,
                        expectedVersion: snapshot.workspace.version,
                        name: normalizedName,
                        colorHex: nil
                    )
                    await applyGeneralSaveResult(
                        replacingWorkspace: updated,
                        field: .name,
                        submittedName: submittedName,
                        submittedColor: colorDraft
                    )
                    finishGeneralSaveFeedback()
                } catch {
                    queuedGeneralFields.removeAll()
                    await handleCommandError(error)
                    return
                }

            case .color:
                guard let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorDraft) else {
                    errorMessage = "工作区颜色必须是 #RRGGBB，例如 #5E5CE6。"
                    successMessage = nil
                    hasEditedGeneral = hasUnsavedGeneralChanges
                    continue
                }
                guard normalizedColor != snapshot.workspace.colorHex else {
                    hasEditedGeneral = hasUnsavedGeneralChanges
                    continue
                }

                let submittedColor = colorDraft
                errorMessage = nil
                successMessage = nil
                do {
                    let updated = try await workspace.updateWorkspace(
                        workspaceID: workspaceID,
                        expectedVersion: snapshot.workspace.version,
                        name: nil,
                        colorHex: normalizedColor
                    )
                    await applyGeneralSaveResult(
                        replacingWorkspace: updated,
                        field: .color,
                        submittedName: nameDraft,
                        submittedColor: submittedColor
                    )
                    finishGeneralSaveFeedback()
                } catch {
                    queuedGeneralFields.removeAll()
                    await handleCommandError(error)
                    return
                }
            }
        }

        if errorMessage == nil, !hasUnsavedGeneralChanges {
            successMessage = "已自动保存。"
        }
    }

    private func applyGeneralSaveResult(
        replacingWorkspace: Workspace,
        field: GeneralField,
        submittedName: String,
        submittedColor: String
    ) async {
        if let loaded = try? await workspace.loadWorkspaceSnapshot(workspaceID: workspaceID) {
            snapshot = loaded
        } else if let current = snapshot {
            snapshot = WorkspaceSnapshot(
                schemaVersion: current.schemaVersion,
                workspace: replacingWorkspace,
                actorRole: current.actorRole,
                users: current.users,
                members: current.members,
                generatedAt: current.generatedAt
            )
        }

        guard let updated = snapshot else { return }
        switch field {
        case .name:
            if nameDraft == submittedName {
                nameDraft = updated.workspace.name
            }
        case .color:
            if colorDraft == submittedColor {
                colorDraft = updated.workspace.colorHex
            }
        }
        hasEditedGeneral = hasUnsavedGeneralChanges
    }

    private func finishGeneralSaveFeedback() {
        guard let snapshot else { return }
        let invalidName = WorkspaceInputValidation.normalizedName(nameDraft) == nil
            && nameDraft != snapshot.workspace.name
        if invalidName {
            errorMessage = "工作区名称去除首尾空格后必须为 1–120 个字符。"
            successMessage = nil
            hasEditedGeneral = true
        } else if hasUnsavedGeneralChanges {
            errorMessage = nil
            successMessage = nil
            hasEditedGeneral = true
        } else {
            errorMessage = nil
            successMessage = "已自动保存。"
            hasEditedGeneral = false
        }
    }

    @discardableResult
    func addSelectedCandidate() async -> Bool {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let candidateID = selectedCandidateID,
              let candidate = candidates.first(where: { $0.id == candidateID })
        else { return false }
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
            return true
        } catch {
            await handleCommandError(error)
            return false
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
        memberPendingRemoval = member
    }

    func confirmRemoval(_ presentedMember: WorkspaceMemberSummary? = nil) async {
        guard let snapshot,
              canManageMembers,
              !isMutatingMembers,
              let member = presentedMember ?? memberPendingRemoval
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
        let preserveGeneralDraft = hasUnsavedGeneralChanges || hasEditedGeneral
        if let loaded = try? await workspace.loadWorkspaceSnapshot(workspaceID: workspaceID) {
            snapshot = loaded
            if preserveGeneralDraft {
                hasEditedGeneral = hasUnsavedGeneralChanges
            } else {
                nameDraft = loaded.workspace.name
                colorDraft = loaded.workspace.colorHex
                hasEditedGeneral = false
            }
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
            if preserveGeneralDraft {
                hasEditedGeneral = hasUnsavedGeneralChanges
            } else {
                nameDraft = replacingWorkspace.name
                colorDraft = replacingWorkspace.colorHex
                hasEditedGeneral = false
            }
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
    @State private var isPresentingNewWorkspace = false
    @State private var isPresentingPermissions = false
    @State private var isPresentingInviteSheet = false
    @FocusState private var isNameFieldFocused: Bool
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

    private var colorPreviewHex: String {
        WorkspaceInputValidation.normalizedColorHex(model.colorDraft) ?? "#8E8E93"
    }

    var body: some View {
        presentedContent
            .task { await model.load() }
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
            .sheet(isPresented: $isPresentingNewWorkspace) {
                NewWorkspaceSheet(workspace: workspace) { _ in
                    workspace.openUtilityTab(.workspaceManagement)
                }
            }
            .sheet(isPresented: $isPresentingInviteSheet, onDismiss: {
                model.resetInviteComposer()
            }) {
                WorkspaceMemberInviteSheet(
                    model: model,
                    minimumHitTarget: minimumHitTarget
                )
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
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func feedbackSection(for scope: WorkspaceManagementModel.FeedbackScope) -> some View {
        if model.feedbackScope == scope {
            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("workspace-management-error")
                    if scope == .general {
                        if model.canRetryGeneralSave {
                            Button("重试保存") {
                                Swift.Task { await model.saveGeneral() }
                            }
                            .frame(minHeight: minimumHitTarget)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("workspace-general-retry")
                        }
                    } else if error.remoteConflict {
                        Button("刷新最新状态") {
                            Swift.Task { await model.retryLoading() }
                        }
                        .frame(minHeight: minimumHitTarget)
                        .accessibilityIdentifier("workspace-management-refresh")
                    }
                }
            } else if scope != .general, let success = model.successMessage {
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
        Section {
            if model.canEditGeneral {
                LabeledContent("名称") {
                    TextField("输入工作区名称", text: $model.nameDraft)
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 220, maxWidth: 340)
                        .focused($isNameFieldFocused)
                        .submitLabel(.done)
                        .onChange(of: model.nameDraft) { _, _ in model.markGeneralEdited() }
                        .onSubmit { Swift.Task { await model.saveGeneralName() } }
                        .onChange(of: isNameFieldFocused) { _, focused in
                            guard !focused, model.hasUnsavedGeneralChanges else { return }
                            Swift.Task { await model.saveGeneralName() }
                        }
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
                        .onChange(of: model.colorDraft) { _, _ in
                            model.markGeneralEdited()
                            guard model.hasUnsavedGeneralChanges else { return }
                            Swift.Task { await model.saveGeneralColor() }
                        }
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
        } header: {
            Text("通用")
        } footer: {
            generalFooter
        }
    }

    @ViewBuilder
    private var generalFooter: some View {
        if model.isSavingGeneral {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在保存…")
            }
            .accessibilityIdentifier("workspace-general-saving")
        } else if model.feedbackScope == .general, model.errorMessage != nil {
            Text("更改尚未保存，请修正或重试。")
                .accessibilityIdentifier("workspace-general-unsaved-hint")
        } else if model.feedbackScope == .general, model.successMessage != nil {
            Text("已自动保存。")
                .accessibilityIdentifier("workspace-general-saved-hint")
        } else {
            Text("完成编辑后自动保存；颜色选择立即生效。")
                .accessibilityIdentifier("workspace-general-autosave-hint")
        }
    }

    @ViewBuilder
    private func membersSection(_ snapshot: WorkspaceSnapshot) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                if model.isPersonal {
                    Label("个人空间仅你本人使用", systemImage: "person.crop.circle")
                        .font(.callout.weight(.medium))
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("workspace-personal-members-message")

                    Divider()

                    ForEach(model.manageableTeamWorkspaces) { team in
                        teamWorkspaceNavigationRow(
                            team,
                            identifier: team.id == model.manageableTeamWorkspaces.first?.id
                                ? "workspace-personal-open-team"
                                : "workspace-personal-open-team-\(team.id)"
                        )
                        if team.id != model.manageableTeamWorkspaces.last?.id {
                            Divider()
                        }
                    }

                    if !model.manageableTeamWorkspaces.isEmpty {
                        Divider()
                    }

                    newTeamWorkspaceButton
                        .padding(.vertical, 6)
                } else if !model.canReadMembers {
                    Label("仅所有者/管理员可查看成员", systemImage: "lock.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("workspace-members-restricted")
                } else if snapshot.memberSummaries.isEmpty {
                    Text("当前工作区没有成员。")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                } else {
                    ForEach(snapshot.memberSummaries) { member in
                        memberRow(member)
                        if member.id != snapshot.memberSummaries.last?.id {
                            Divider()
                        }
                    }
                }

                if model.canManageMembers, !model.isPersonal {
                    if !snapshot.memberSummaries.isEmpty {
                        Divider()
                    }
                    inviteMemberButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-members-list")
        } header: {
            Text("成员")
        } footer: {
            if model.isPersonal {
                Text("邀请成员需要使用团队工作区；个人空间不会被自动共享。")
            }
        }
    }

    private var inviteMemberButton: some View {
        Button {
            isPresentingInviteSheet = true
        } label: {
            Label("邀请成员…", systemImage: "person.badge.plus")
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(
                    maxWidth: .infinity,
                    minHeight: max(44, minimumHitTarget),
                    alignment: .leading
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("邀请成员")
        .accessibilityHint("打开邀请成员表单")
        .accessibilityIdentifier("workspace-invite-open")
    }

    private func teamWorkspaceNavigationRow(
        _ team: Workspace,
        identifier: String
    ) -> some View {
        Button {
            openTeamWorkspaceForMembership(team)
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(hex: team.colorHex))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(team.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("打开团队工作区并邀请成员")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: max(44, minimumHitTarget), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(team.name)，打开团队工作区并邀请成员")
        .accessibilityIdentifier(identifier)
    }

    private var newTeamWorkspaceButton: some View {
        Button {
            isPresentingNewWorkspace = true
        } label: {
            Label("新建团队工作区…", systemImage: "plus")
                .frame(minHeight: minimumHitTarget)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .accessibilityIdentifier("workspace-personal-create-team")
    }

    private func openTeamWorkspaceForMembership(_ team: Workspace) {
        Swift.Task {
            await workspace.switchWorkspaceForManagement(team.id)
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
        Section {
            LabeledContent("当前角色", value: snapshot.actorRole.title)
                .accessibilityIdentifier("workspace-current-role")

            if !model.isPersonal {
                Button {
                    isPresentingPermissions = true
                } label: {
                    HStack(spacing: 8) {
                        Text("角色与项目权限")
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: minimumHitTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("角色与项目权限")
                .accessibilityValue("查看")
                .accessibilityHint("查看工作区角色能力与项目角色摘要")
                .accessibilityIdentifier("workspace-permissions-disclosure")
                .popover(isPresented: $isPresentingPermissions) {
                    WorkspacePermissionsPopover(
                        actorRole: snapshot.actorRole,
                        projects: workspace.projects
                    )
                    .presentationCompactAdaptation(.popover)
                }
            }
        } header: {
            Text("权限")
        } footer: {
            if model.isPersonal {
                Text("个人空间不会共享成员；所有内容仅你可访问。")
            } else {
                Text("查看各工作区角色与项目角色的权限摘要。")
            }
        }
    }
}

private struct WorkspaceMemberInviteSheet: View {
    @ObservedObject var model: WorkspaceManagementModel
    let minimumHitTarget: CGFloat
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if model.feedbackScope == .members, let error = model.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("workspace-management-error")
                    }
                }

                Section {
                    TextField("搜索姓名或账号", text: $model.candidateQuery)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isMutatingMembers)
                        .accessibilityLabel("搜索成员")
                        .accessibilityIdentifier("workspace-member-search")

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
                                        .accessibilityHidden(true)
                                    Text(candidate.displayName)
                                    Spacer(minLength: 8)
                                    if model.selectedCandidateID == candidate.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: max(44, minimumHitTarget),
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
                } header: {
                    Text("选择成员")
                } footer: {
                    Text("仅可邀请已有 Kshift 账号；邀请将由服务端校验并立即生效。")
                }

                if !model.addableRoles.isEmpty {
                    Section("成员权限") {
                        Picker("邀请角色", selection: $model.selectedCandidateRole) {
                            ForEach(model.addableRoles) { role in
                                Text(role.title).tag(role)
                            }
                        }
                        .pickerStyle(.menu)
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
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("邀请成员")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .disabled(model.isMutatingMembers)
                    .accessibilityIdentifier("workspace-invite-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Swift.Task {
                            if await model.addSelectedCandidate() {
                                dismiss()
                            }
                        }
                    } label: {
                        if model.isMutatingMembers {
                            ProgressView()
                                .controlSize(.small)
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        } else {
                            Text(model.selectedCandidateName.map { "邀请 \($0)" } ?? "邀请")
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        }
                    }
                    .disabled(model.selectedCandidateID == nil || model.isMutatingMembers)
                    .accessibilityIdentifier("workspace-member-add")
                }
            }
        }
        .frame(
            minWidth: 440,
            idealWidth: 480,
            maxWidth: 520,
            minHeight: 360,
            idealHeight: 420,
            maxHeight: 560
        )
        .presentationSizing(.fitted)
        .presentationDetents([.large])
        .task(id: model.candidateQuery) {
            guard model.canManageMembers else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await model.loadCandidates()
        }
    }
}

private struct WorkspacePermissionsPopover: View {
    let actorRole: WorkspaceRole
    let projects: [ProjectSummary]

    var body: some View {
        Form {
            Section("工作区角色") {
                ForEach(WorkspaceRole.allCases) { role in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: role.symbol)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(role.title)
                                    .font(.callout.weight(.medium))
                                if role == actorRole {
                                    Text("当前")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(Self.roleCapabilitySummary(role))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        "\(role.title)\(role == actorRole ? "，当前角色" : "")：\(Self.roleCapabilitySummary(role))"
                    )
                }
            }

            Section("项目角色") {
                if projects.isEmpty {
                    Text("当前工作区没有项目。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(projects) { project in
                        LabeledContent(project.name, value: project.role?.title ?? "未加入项目")
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(project.name)：\(project.role?.title ?? "未加入项目")")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(
            minWidth: 320,
            idealWidth: 380,
            maxWidth: 420,
            minHeight: 360,
            idealHeight: 460,
            maxHeight: 560
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-permissions-matrix")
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
