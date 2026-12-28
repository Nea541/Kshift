import Foundation
import KshiftCore
import SwiftUI

public enum ProjectTabState: Equatable, Sendable {
    case launcher
    case idle
    case loading
    case ready
    case restricted(String)
    case unavailable(String)
    case failed(String)

    public var title: String {
        switch self {
        case .launcher: "新项目"
        case .idle: "等待打开"
        case .loading: "正在加载"
        case .ready: "已加载"
        case .restricted: "未加入项目"
        case .unavailable: "不可访问"
        case .failed: "加载失败"
        }
    }

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var errorMessage: String? {
        switch self {
        case let .restricted(message), let .unavailable(message), let .failed(message): message
        case .launcher, .idle, .loading, .ready: nil
        }
    }
}

public enum WorkspaceUtilityTabKind: String, Codable, CaseIterable, Hashable, Sendable {
    case settings
    case workspaceManagement

    public func title(for workspaceKind: WorkspaceKind?) -> String {
        switch self {
        case .settings:
            return workspaceKind == .personal ? "个人设置" : "设置"
        case .workspaceManagement:
            return "管理工作区"
        }
    }

    public var systemImage: String {
        switch self {
        case .settings: "gearshape"
        case .workspaceManagement: "slider.horizontal.3"
        }
    }

    public var accessibilityIdentifier: String {
        switch self {
        case .settings: "workspace-tab-settings"
        case .workspaceManagement: "workspace-tab-management"
        }
    }
}

public struct WorkspaceColorOption: Identifiable, Hashable, Sendable {
    public let title: String
    public let hex: String

    public var id: String { hex }

    public init(title: String, hex: String) {
        self.title = title
        self.hex = hex
    }

    public static let palette: [WorkspaceColorOption] = [
        .init(title: "蓝色", hex: "#0A84FF"),
        .init(title: "紫色", hex: "#5E5CE6"),
        .init(title: "粉色", hex: "#FF375F"),
        .init(title: "橙色", hex: "#FF9F0A"),
        .init(title: "绿色", hex: "#30D158"),
        .init(title: "石墨", hex: "#8E8E93"),
    ]

    public static func options(including colorHex: String?) -> [WorkspaceColorOption] {
        let normalized = WorkspaceInputValidation.normalizedColorHex(colorHex ?? "")
            ?? palette[0].hex
        if palette.contains(where: { $0.hex == normalized }) {
            return palette
        }
        return palette + [WorkspaceColorOption(title: "当前颜色", hex: normalized)]
    }
}

@MainActor
public final class ProjectTabSession: ObservableObject, Identifiable {
    public let id: UUID
    public let workspaceID: String?
    public let utilityKind: WorkspaceUtilityTabKind?
    @Published public private(set) var projectID: String?
    @Published public private(set) var projectName: String
    @Published public private(set) var state: ProjectTabState
    @Published public private(set) var model: AppModel?
    @Published var workListSession: WorkListSession?
    @Published public private(set) var githubBinding: GitHubBindingSummary?
    @Published public private(set) var githubSync: GitHubSyncSnapshot?

    public init(
        id: UUID = UUID(),
        workspaceID: String? = nil,
        project: ProjectSummary? = nil,
        utilityKind: WorkspaceUtilityTabKind? = nil,
        state: ProjectTabState? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID ?? project?.workspaceID
        self.utilityKind = utilityKind
        projectID = utilityKind == nil ? project?.id : nil
        if let utilityKind {
            projectName = utilityKind.title(for: nil)
        } else {
            projectName = project?.name ?? "新项目"
        }
        if let state {
            self.state = state
        } else if utilityKind != nil {
            self.state = .idle
        } else {
            self.state = project == nil ? .launcher : .idle
        }
        githubBinding = utilityKind == nil ? project?.githubBinding : nil
    }

    public var isUtility: Bool { utilityKind != nil }

    public var isLauncher: Bool { utilityKind == nil && projectID == nil }

    public var repositoryFullName: String? {
        githubBinding?.repository?.fullName
    }

    public var githubPendingCount: UInt32 {
        githubSync?.pendingStreams ?? 0
    }

    public var githubHealthTitle: String? {
        guard let binding = githubBinding else { return nil }
        if !binding.permissionAllowed { return "需重新授权" }
        switch binding.freshness {
        case .backfilling:
            if let sync = githubSync {
                return "回填 \(sync.completedStreams)/\(sync.totalStreams)"
            }
            return "正在回填"
        case .fresh: return "已同步"
        case .stale: return "同步已过期"
        case .unauthorized: return "需重新授权"
        case .error: return "同步失败"
        case .disabled: return "同步已停用"
        case .unknown: return "状态未知"
        }
    }

    public var canClose: Bool { true }

    func bind(_ project: ProjectSummary) {
        projectID = project.id
        projectName = project.name
        githubBinding = project.githubBinding
        githubSync = nil
        model = nil
        workListSession = nil
        state = .idle
    }

    func updateProjectMetadata(_ project: ProjectSummary) {
        projectName = project.name
        githubBinding = project.githubBinding
    }

    func updateGitHubSync(
        binding: GitHubBindingSummary,
        snapshot: GitHubSyncSnapshot?
    ) {
        githubBinding = binding
        githubSync = snapshot
    }

    func markLauncher() {
        projectID = nil
        projectName = "新项目"
        githubBinding = nil
        githubSync = nil
        model = nil
        workListSession = nil
        state = .launcher
    }

    func markLoading() {
        state = .loading
    }

    func attach(
        model: AppModel,
        workListPreferencesStore: WorkListPreferencesStore = WorkListPreferencesStore()
    ) {
        self.model = model
        workListSession = WorkListSession(
            model: model,
            tabID: id,
            workspaceID: workspaceID,
            preferencesStore: workListPreferencesStore
        )
        state = .ready
    }

    func markRestricted(_ message: String) {
        model = nil
        workListSession = nil
        githubSync = nil
        state = .restricted(message)
    }

    func markUnavailable(_ message: String) {
        model = nil
        workListSession = nil
        githubSync = nil
        state = .unavailable(message)
    }

    func markFailed(_ message: String) {
        model = nil
        workListSession = nil
        state = .failed(message)
    }
}

public struct WorkspaceTabRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var projectID: String?
    public var projectName: String
    public var utilityKind: WorkspaceUtilityTabKind?

    public init(
        id: UUID,
        projectID: String?,
        projectName: String,
        utilityKind: WorkspaceUtilityTabKind? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.projectName = projectName
        self.utilityKind = utilityKind
    }
}

public struct WorkspacePreferences: Codable, Equatable, Sendable {
    public var tabs: [WorkspaceTabRecord]
    public var activeTabID: UUID?
    public var personalHomeVersion: Int?

    public init(
        tabs: [WorkspaceTabRecord] = [],
        activeTabID: UUID? = nil,
        personalHomeVersion: Int? = nil
    ) {
        self.tabs = tabs
        self.activeTabID = activeTabID
        self.personalHomeVersion = personalHomeVersion
    }
}

public final class WorkspacePreferencesStore {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "kshift.workspace-tabs.v1"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> WorkspacePreferences? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WorkspacePreferences.self, from: data)
    }

    public func save(_ preferences: WorkspacePreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: key)
    }

    public func remove() {
        defaults.removeObject(forKey: key)
    }

    /// Workspace-scoped tab preferences keep each Workspace's Tab set and
    /// active selection independent while retaining the legacy unscoped API.
    public func load(workspaceID: String) -> WorkspacePreferences? {
        guard let data = defaults.data(forKey: workspaceKey(workspaceID)) else { return nil }
        return try? JSONDecoder().decode(WorkspacePreferences.self, from: data)
    }

    public func save(_ preferences: WorkspacePreferences, workspaceID: String) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: workspaceKey(workspaceID))
    }

    public func remove(workspaceID: String) {
        defaults.removeObject(forKey: workspaceKey(workspaceID))
    }

    private func workspaceKey(_ workspaceID: String) -> String {
        "\(key).\(workspaceID)"
    }
}

/// Persists one-time local personal-workspace onboarding completion per actor.
/// The completion flag is client preference only; Workspace name and color
/// remain server authoritative through the existing Workspace command contract.
public final class WorkspaceOnboardingStore {
    public static let currentVersion = 1
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "kshift.workspace-onboarding.v1"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func completionVersion(actorID: String) -> Int {
        defaults.integer(forKey: completionKey(actorID: actorID))
    }

    public func hasCompleted(actorID: String) -> Bool {
        completionVersion(actorID: actorID) >= Self.currentVersion
    }

    public func markCompleted(actorID: String, version: Int = WorkspaceOnboardingStore.currentVersion) {
        defaults.set(max(version, Self.currentVersion), forKey: completionKey(actorID: actorID))
    }

    public func remove(actorID: String) {
        defaults.removeObject(forKey: completionKey(actorID: actorID))
    }

    private func completionKey(actorID: String) -> String {
        "\(key).\(actorID)"
    }
}

/// Persists the user's explicit Workspace choice per authenticated actor.
public final class WorkspaceSelectionStore {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "kshift.workspace-selection.v1"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func selectedWorkspaceID(actorID: String) -> String? {
        guard let data = defaults.data(forKey: key),
              let map = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return nil
        }
        return map[actorID]
    }

    public func save(workspaceID: String?, actorID: String) {
        var map: [String: String] = [:]
        if let data = defaults.data(forKey: key),
           let stored = try? JSONDecoder().decode([String: String].self, from: data) {
            map = stored
        }
        if let workspaceID, !workspaceID.isEmpty {
            map[actorID] = workspaceID
        } else {
            map.removeValue(forKey: actorID)
        }
        guard let data = try? JSONEncoder().encode(map) else { return }
        defaults.set(data, forKey: key)
    }
}
