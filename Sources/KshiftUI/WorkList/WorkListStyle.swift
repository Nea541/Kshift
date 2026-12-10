import KshiftCore
import KshiftPresentation
import SwiftUI

/// Stable hand-off from Work List peek to the Source Reader delivered by #229.
/// Work List never loads or renders raw provider bodies itself.
public struct KshiftOpenSourceRequest: Identifiable, Hashable, Sendable {
    public let itemID: WorkItemID
    public let projectID: String
    public let bindingID: String?
    public let objectID: String
    public let webURL: String?
    public let sourceVersion: String?
    public let freshness: WorkItemFreshness

    public var id: String { "\(itemID.id)|\(objectID)" }

    public init(
        itemID: WorkItemID,
        projectID: String,
        bindingID: String?,
        objectID: String,
        webURL: String?,
        sourceVersion: String?,
        freshness: WorkItemFreshness
    ) {
        self.itemID = itemID
        self.projectID = projectID
        self.bindingID = bindingID
        self.objectID = objectID
        self.webURL = webURL
        self.sourceVersion = sourceVersion
        self.freshness = freshness
    }
}

public typealias KshiftOpenSourceHandler = @MainActor (KshiftOpenSourceRequest) -> Void

private struct KshiftOpenSourceActionKey: EnvironmentKey {
    static let defaultValue: KshiftOpenSourceHandler? = nil
}

public extension EnvironmentValues {
    var kshiftOpenSourceAction: KshiftOpenSourceHandler? {
        get { self[KshiftOpenSourceActionKey.self] }
        set { self[KshiftOpenSourceActionKey.self] = newValue }
    }
}

extension WorkItemStatus {
    var tint: Color {
        switch self {
        case .todo: Color.secondary
        case .inProgress: Color(hex: "#0A84FF")
        case .review: Color(hex: "#BF5AF2")
        case .blocked: Color(hex: "#FF9F0A")
        case .done: Color(hex: "#30D158")
        }
    }
}

extension WorkItemPriority {
    var tint: Color {
        switch self {
        case .none: Color.secondary
        case .low: Color(hex: "#64D2FF")
        case .medium: Color(hex: "#FFD60A")
        case .high: Color(hex: "#FF9F0A")
        case .urgent: Color(hex: "#FF453A")
        }
    }
}

extension WorkItemFreshness {
    var tint: Color {
        switch self {
        case .fresh: Color(hex: "#30D158")
        case .backfilling: Color(hex: "#0A84FF")
        case .stale: Color(hex: "#FF9F0A")
        case .unauthorized, .error: Color(hex: "#FF453A")
        case .disabled, .unknown: Color.secondary
        }
    }
}

extension WorkItemKind {
    var tint: Color {
        switch self {
        case .task: Color(hex: "#0A84FF")
        case .issue: Color(hex: "#30D158")
        case .pullRequest: Color(hex: "#BF5AF2")
        case .discussion: Color(hex: "#FF9F0A")
        case .commit: Color(hex: "#64D2FF")
        case .review: Color(hex: "#FFD60A")
        case .checkRun: Color(hex: "#5E5CE6")
        }
    }
}

struct WorkItemStatusBadge: View {
    let status: WorkItemStatus
    var compact = false

    var body: some View {
        Label(status.title, systemImage: status.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status.tint)
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 3 : 4)
            .background(status.tint.opacity(0.12), in: Capsule())
            .accessibilityLabel("状态 \(status.title)")
    }
}

struct WorkItemPriorityBadge: View {
    let priority: WorkItemPriority

    var body: some View {
        Text(priority.title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(priority.tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(priority.tint.opacity(0.12), in: Capsule())
            .accessibilityLabel("优先级 \(priority.title)")
    }
}

struct WorkItemSourceBadge: View {
    let item: WorkItem
    var showsFreshness = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: item.kind.symbol)
                .foregroundStyle(item.kind.tint)
            Text(shortTitle)
                .lineLimit(1)
            if showsFreshness, !item.source.freshness.isFresh {
                Circle()
                    .fill(item.source.freshness.tint)
                    .frame(width: 6, height: 6)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.55), in: Capsule())
        .accessibilityLabel(accessibilityText)
    }

    private var shortTitle: String {
        if let number = item.source.metadata.number {
            return "\(item.kind.title) #\(number)"
        }
        if let sha = item.source.metadata.shortSHA {
            return "Commit \(sha)"
        }
        return item.kind.title
    }

    private var accessibilityText: String {
        var text = "\(item.source.provider.title) \(item.kind.title)"
        if let number = item.source.metadata.number {
            text += " #\(number)"
        }
        if !item.source.freshness.isFresh {
            text += "，\(item.source.freshness.title)"
        }
        return text
    }
}

struct WorkItemDemandBadge: View {
    var body: some View {
        Label("需求单", systemImage: "bubble.left.and.text.bubble.right")
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color(hex: "#FF9F0A"))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color(hex: "#FF9F0A").opacity(0.13), in: Capsule())
            .accessibilityLabel("需求单")
    }
}

struct WorkItemAggregateChips: View {
    let aggregate: WorkItemAggregate
    var showsWhenEmpty = false

    var body: some View {
        if aggregate.total > 0 || showsWhenEmpty {
            HStack(spacing: 5) {
                if aggregate.total > 0 {
                    chip(
                        "\(aggregate.done)/\(aggregate.total)",
                        symbol: "checklist",
                        color: aggregate.done == aggregate.total ? Color(hex: "#30D158") : Color.secondary
                    )
                }
                if aggregate.blocked > 0 {
                    chip("\(aggregate.blocked)", symbol: "exclamationmark.octagon.fill", color: Color(hex: "#FF9F0A"))
                }
                if aggregate.overdue > 0 {
                    chip("\(aggregate.overdue)", symbol: "clock.badge.exclamationmark", color: Color(hex: "#FF453A"))
                }
                if aggregate.review > 0 {
                    chip("\(aggregate.review)", symbol: "eye.fill", color: Color(hex: "#BF5AF2"))
                }
                if aggregate.stale > 0 {
                    chip("\(aggregate.stale)", symbol: "arrow.triangle.2.circlepath", color: Color(hex: "#FF9F0A"))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private func chip(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.10), in: Capsule())
    }

    private var accessibilityText: String {
        "子事项 \(aggregate.total) 项，完成 \(aggregate.done) 项，阻塞 \(aggregate.blocked) 项，逾期 \(aggregate.overdue) 项，Review \(aggregate.review) 项，过期 \(aggregate.stale) 项"
    }
}

struct WorkItemFreshnessBadge: View {
    let source: WorkItemSource

    var body: some View {
        if !source.freshness.isFresh || source.isTruncated {
            Label(
                source.isTruncated ? "截断" : source.freshness.title,
                systemImage: source.isTruncated ? "text.line.last.and.arrowtriangle.forward" : "arrow.triangle.2.circlepath"
            )
            .font(.caption2.weight(.semibold))
            .foregroundStyle(source.isTruncated ? Color(hex: "#FF9F0A") : source.freshness.tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                (source.isTruncated ? Color(hex: "#FF9F0A") : source.freshness.tint).opacity(0.12),
                in: Capsule()
            )
        }
    }
}

struct WorkItemOwnerStack: View {
    let model: AppModel
    let item: WorkItem
    var compact = false

    private var people: [Person] {
        item.assigneeIDs.compactMap { id in
            model.people.first { $0.id == id }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            AssigneeAvatarStack(people: people, size: compact ? 20 : 24)
            Text(model.assigneeNames(for: item))
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.assigneeNames(for: item))
    }
}

extension AppModel {
    func assigneeNames(for item: WorkItem) -> String {
        guard !item.assigneeIDs.isEmpty else { return "未分配" }
        return item.assigneeIDs.map { id in
            people.first(where: { $0.id == id })?.name ?? id
        }.joined(separator: "、")
    }
}

enum WorkListDate {
    static func date(from iso: String?, timeZone: TimeZone) -> Date? {
        guard let iso else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func iso(from date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func addingDays(_ days: Int, to date: Date, timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func daysBetween(_ start: Date, and end: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
    }
}
