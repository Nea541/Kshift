import Foundation
import SwiftUI

public enum WorkspaceGuideTopic: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case switchViews
    case openProject
    case createTodo
    case completeTodo
    case quickEdit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .switchViews: "切换工作视图"
        case .openProject: "打开或新建项目"
        case .createTodo: "创建一个 Todo"
        case .completeTodo: "完成 Todo"
        case .quickEdit: "快速编辑与详情"
        }
    }

    public var detail: String {
        switch self {
        case .switchViews:
            "左侧的人员排期、工作列表、看板和日历共用同一份数据；不同视图只是处理任务的方式不同。"
        case .openProject:
            "点击顶部 + 打开项目启动器，选择已有项目，或新建项目、从 GitHub 导入。"
        case .createTodo:
            "在打开的具体项目中点击顶部 +，填写标题与 Markdown 描述，保存后立即出现在待办、看板与日历。"
        case .completeTodo:
            "打开具体项目后，在看板卡片左侧点击圆圈即可完成；再点一次会恢复为待处理。也可以在任务详情里修改状态。"
        case .quickEdit:
            "点击任务卡片、工作列表行或日历事件可打开快速编辑或预览；完整 Markdown、时间和提醒在详情中编辑。"
        }
    }

    public var systemImage: String {
        switch self {
        case .switchViews: "rectangle.3.group"
        case .openProject: "folder.badge.plus"
        case .createTodo: "plus.square"
        case .completeTodo: "checkmark.circle"
        case .quickEdit: "square.and.pencil"
        }
    }

    public var actionTitle: String? {
        switch self {
        case .switchViews: "看工作列表"
        case .openProject: "打开启动器"
        case .createTodo: "新建任务"
        case .completeTodo: "去看板"
        case .quickEdit: nil
        }
    }
}

public enum WorkspaceGuideSurface: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case personalLauncher
    case personalAggregateBoard
    case personalAggregateWorkList
    case personalAggregateCalendar
    case personalAggregatePeopleSchedule
    case projectBoard
    case projectWorkList
    case projectCalendar
    case projectPeopleSchedule

    public var id: String { rawValue }

    public var tip: WorkspaceGuideTip {
        switch self {
        case .personalLauncher:
            WorkspaceGuideTip(
                title: "从项目开始",
                message: "在下方选择已有项目，或点击顶部 + 新建项目。打开具体项目后，左侧工作视图可新建、编辑和完成 Todo。",
                systemImage: "folder.badge.plus",
                action: nil
            )
        case .personalAggregateBoard:
            WorkspaceGuideTip(
                title: "完成 Todo 要在具体项目中",
                message: "这里是个人项目的只读汇总。点击 + 打开具体项目后，在看板卡片左侧点击圆圈即可完成；再点一次恢复为待处理。",
                systemImage: "lightbulb",
                action: .openProjectLauncher
            )
        case .personalAggregateWorkList:
            WorkspaceGuideTip(
                title: "个人工作列表是跨项目汇总",
                message: "选择任务行可查看详情；要新建任务或修改状态，请打开具体项目。",
                systemImage: "lightbulb",
                action: .openProjectLauncher
            )
        case .personalAggregateCalendar:
            WorkspaceGuideTip(
                title: "个人日历是跨项目汇总",
                message: "点击事件可查看详情；要创建时间块或修改时间，请打开具体项目。",
                systemImage: "lightbulb",
                action: .openProjectLauncher
            )
        case .personalAggregatePeopleSchedule:
            WorkspaceGuideTip(
                title: "个人排期汇总所有项目",
                message: "点击任务条可查看详情；打开具体项目后即可编辑负责人、状态和时间。",
                systemImage: "lightbulb",
                action: .openProjectLauncher
            )
        case .projectBoard:
            WorkspaceGuideTip(
                title: "完成 Todo",
                message: "点击卡片左侧的圆圈标记完成，再点一次会恢复为待处理。点击卡片本身可打开快速编辑。",
                systemImage: "lightbulb",
                action: nil
            )
        case .projectWorkList:
            WorkspaceGuideTip(
                title: "处理 Todo",
                message: "选择任务行在右侧查看详情并修改状态；顶部 + 可新建任务，⌘F 打开搜索。",
                systemImage: "lightbulb",
                action: nil
            )
        case .projectCalendar:
            WorkspaceGuideTip(
                title: "在日历中安排时间",
                message: "双击空白时间格可新建时间块；单击空白区域不会创建。点击事件可快速编辑或查看详情。",
                systemImage: "lightbulb",
                action: nil
            )
        case .projectPeopleSchedule:
            WorkspaceGuideTip(
                title: "查看人员排期",
                message: "点击任务条可快速编辑；使用日、三日、周、月切换时间范围，双击空白处可新建任务。",
                systemImage: "lightbulb",
                action: nil
            )
        }
    }
}

public enum WorkspaceGuideTipAction: String, Codable, Hashable, Sendable {
    case openProjectLauncher

    public var title: String {
        switch self {
        case .openProjectLauncher: "打开项目启动器"
        }
    }
}

public struct WorkspaceGuideTip: Equatable, Sendable {
    public let title: String
    public let message: String
    public let systemImage: String
    public let action: WorkspaceGuideTipAction?

    public init(
        title: String,
        message: String,
        systemImage: String,
        action: WorkspaceGuideTipAction?
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.action = action
    }
}

public struct WorkspaceGuideProgress: Codable, Equatable, Sendable {
    public var hasSeenChecklist: Bool
    public var completedTopics: Set<WorkspaceGuideTopic>
    public var dismissedSurfaces: Set<WorkspaceGuideSurface>

    public init(
        hasSeenChecklist: Bool = false,
        completedTopics: Set<WorkspaceGuideTopic> = [],
        dismissedSurfaces: Set<WorkspaceGuideSurface> = []
    ) {
        self.hasSeenChecklist = hasSeenChecklist
        self.completedTopics = completedTopics
        self.dismissedSurfaces = dismissedSurfaces
    }
}

/// Device-local progress for the Notion-style operation guide. It never
/// replaces server authoritative task or Workspace state.
public final class WorkspaceGuideStore {
    private let defaults: UserDefaults
    private let keyPrefix: String

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "kshift.workspace-guide.v1"
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    public func progress(actorID: String) -> WorkspaceGuideProgress {
        guard let data = defaults.data(forKey: key(actorID: actorID)),
              let value = try? JSONDecoder().decode(WorkspaceGuideProgress.self, from: data)
        else {
            return WorkspaceGuideProgress()
        }
        return value
    }

    public func hasSeenChecklist(actorID: String) -> Bool {
        progress(actorID: actorID).hasSeenChecklist
    }

    public func completedTopics(actorID: String) -> Set<WorkspaceGuideTopic> {
        progress(actorID: actorID).completedTopics
    }

    public func dismissedSurfaces(actorID: String) -> Set<WorkspaceGuideSurface> {
        progress(actorID: actorID).dismissedSurfaces
    }

    public func markChecklistSeen(actorID: String) {
        update(actorID: actorID) { $0.hasSeenChecklist = true }
    }

    public func setTopic(_ topic: WorkspaceGuideTopic, completed: Bool, actorID: String) {
        update(actorID: actorID) { progress in
            if completed {
                progress.completedTopics.insert(topic)
            } else {
                progress.completedTopics.remove(topic)
            }
        }
    }

    public func dismiss(surface: WorkspaceGuideSurface, actorID: String) {
        update(actorID: actorID) { $0.dismissedSurfaces.insert(surface) }
    }

    /// Test/release automation helper that suppresses both automatic checklist
    /// presentation and first-visit context tips for the actor.
    public func suppress(actorID: String) {
        update(actorID: actorID) { progress in
            progress.hasSeenChecklist = true
            progress.dismissedSurfaces = Set(WorkspaceGuideSurface.allCases)
        }
    }

    public func remove(actorID: String) {
        defaults.removeObject(forKey: key(actorID: actorID))
    }

    private func update(actorID: String, mutate: (inout WorkspaceGuideProgress) -> Void) {
        var value = progress(actorID: actorID)
        mutate(&value)
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key(actorID: actorID))
    }

    private func key(actorID: String) -> String {
        "\(keyPrefix).\(actorID)"
    }
}

public typealias WorkspaceGuideRecorder = @MainActor (WorkspaceGuideTopic) -> Void

private struct WorkspaceGuideRecorderKey: EnvironmentKey {
    static let defaultValue: WorkspaceGuideRecorder? = nil
}

extension EnvironmentValues {
    var workspaceGuideRecorder: WorkspaceGuideRecorder? {
        get { self[WorkspaceGuideRecorderKey.self] }
        set { self[WorkspaceGuideRecorderKey.self] = newValue }
    }
}
