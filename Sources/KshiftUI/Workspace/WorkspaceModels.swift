import Foundation
import KshiftCore
import SwiftUI

public enum ProjectTabState: Equatable, Sendable {
    case launcher
    case idle
    case loading
    case ready
    case unavailable(String)
    case failed(String)

    public var title: String {
        switch self {
        case .launcher: "新项目"
        case .idle: "等待打开"
        case .loading: "正在加载"
        case .ready: "已加载"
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
        case let .unavailable(message), let .failed(message): message
        case .launcher, .idle, .loading, .ready: nil
        }
    }
}

@MainActor
public final class ProjectTabSession: ObservableObject, Identifiable {
    public let id: UUID
    @Published public private(set) var projectID: String?
    @Published public private(set) var projectName: String
    @Published public private(set) var state: ProjectTabState
    @Published public private(set) var model: AppModel?
    @Published var workListSession: WorkListSession?
    @Published public private(set) var githubBinding: GitHubBindingSummary?
    @Published public private(set) var githubSync: GitHubSyncSnapshot?
    @Published public private(set) var githubStatusError: String?

    public init(
        id: UUID = UUID(),
        project: ProjectSummary? = nil,
        state: ProjectTabState? = nil
    ) {
        self.id = id
        projectID = project?.id
        projectName = project?.name ?? "新项目"
        self.state = state ?? (project == nil ? .launcher : .idle)
        githubBinding = project?.githubBinding
        githubStatusError = nil
    }

    public var isLauncher: Bool { projectID == nil }

    public var repositoryFullName: String? {
        githubBinding?.repository?.fullName
    }

    public var githubPendingCount: UInt32 {
        githubSync?.pendingStreams ?? 0
    }

    public var githubProgressDetail: String? {
        guard githubBinding?.freshness == .backfilling,
              let sync = githubSync
        else { return nil }
        return "\(sync.objectsSeen) 项 · \(sync.pagesSeen) 页"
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
        githubStatusError = nil
        model = nil
        workListSession = nil
        state = .idle
    }

    func updateProjectMetadata(_ project: ProjectSummary) {
        projectName = project.name
        githubBinding = project.githubBinding
        githubStatusError = nil
    }

    func updateGitHubSync(
        binding: GitHubBindingSummary,
        snapshot: GitHubSyncSnapshot?
    ) {
        githubBinding = binding
        githubSync = snapshot
        githubStatusError = nil
    }

    func markGitHubStatusError(_ message: String) {
        githubStatusError = message
    }

    func markLauncher() {
        projectID = nil
        projectName = "新项目"
        githubBinding = nil
        githubSync = nil
        githubStatusError = nil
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
            preferencesStore: workListPreferencesStore
        )
        state = .ready
    }

    func markUnavailable(_ message: String) {
        model = nil
        workListSession = nil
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

    public init(id: UUID, projectID: String?, projectName: String) {
        self.id = id
        self.projectID = projectID
        self.projectName = projectName
    }
}

public struct WorkspacePreferences: Codable, Equatable, Sendable {
    public var tabs: [WorkspaceTabRecord]
    public var activeTabID: UUID?

    public init(tabs: [WorkspaceTabRecord] = [], activeTabID: UUID? = nil) {
        self.tabs = tabs
        self.activeTabID = activeTabID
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
}
