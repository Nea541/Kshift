import Foundation
import KshiftCore
import UserNotifications

struct TaskReminderOption: Identifiable, Hashable, Sendable {
    let minutesBefore: Int?

    var id: String {
        minutesBefore.map(String.init) ?? "none"
    }

    var title: String {
        TaskReminderPolicy.title(for: minutesBefore)
    }
}

struct TaskRepeatOption: Identifiable, Hashable, Sendable {
    let rule: TaskRepeatRule?

    var id: String {
        rule?.wireValue ?? "none"
    }

    var title: String {
        TaskRepeatPolicy.title(for: rule)
    }
}

struct TaskTravelOption: Identifiable, Hashable, Sendable {
    let minutesBefore: Int?

    var id: String {
        minutesBefore.map(String.init) ?? "none"
    }

    var title: String {
        TaskTravelPolicy.title(for: minutesBefore)
    }
}

enum TaskReminderPolicy {
    static let allDayAnchorMinute = 9 * 60

    static let options: [TaskReminderOption] = [
        TaskReminderOption(minutesBefore: nil),
        TaskReminderOption(minutesBefore: 0),
        TaskReminderOption(minutesBefore: 5),
        TaskReminderOption(minutesBefore: 15),
        TaskReminderOption(minutesBefore: 30),
        TaskReminderOption(minutesBefore: 60),
        TaskReminderOption(minutesBefore: 120),
        TaskReminderOption(minutesBefore: 1_440),
    ]

    static func title(for minutes: Int?) -> String {
        switch minutes {
        case nil:
            return "无"
        case 0:
            return "开始时"
        case 5:
            return "提前 5 分钟"
        case 15:
            return "提前 15 分钟"
        case 30:
            return "提前 30 分钟"
        case 60:
            return "提前 1 小时"
        case 120:
            return "提前 2 小时"
        case 1_440:
            return "提前 1 天"
        case let value?:
            if value < 60 {
                return "提前 \(value) 分钟"
            }
            let hours = value / 60
            let remainder = value % 60
            return remainder == 0 ? "提前 \(hours) 小时" : "提前 \(hours) 小时 \(remainder) 分钟"
        }
    }

    static func compactTitle(for minutes: Int?) -> String {
        switch minutes {
        case 0:
            return "开始时"
        case let value?:
            return title(for: value).replacingOccurrences(of: "提前 ", with: "")
        case nil:
            return "无"
        }
    }

    static func notificationBody(for minutes: Int) -> String {
        minutes == 0 ? "任务开始时提醒" : "\(title(for: minutes))提醒"
    }

    static func fireDate(for task: TaskItem, calendar: Calendar) -> Date? {
        guard let minutes = task.reminderMinutesBefore, minutes >= 0 else { return nil }
        let dateString = task.plannedOn ?? task.startsOn ?? task.dueDate
        guard let day = KshiftDate.date(from: dateString, calendar: calendar) else { return nil }
        return fireDate(
            day: day,
            timeBlock: task.timeBlock,
            minutesBefore: minutes,
            calendar: calendar
        )
    }

    static func fireDate(for draft: TaskDraft, calendar: Calendar) -> Date? {
        guard let minutes = draft.reminderMinutesBefore, minutes >= 0 else { return nil }
        let day = draft.plannedDate ?? draft.startDate ?? draft.dueDate
        return fireDate(
            day: day,
            timeBlock: draft.timeBlock,
            minutesBefore: minutes,
            calendar: calendar
        )
    }

    private static func fireDate(
        day: Date,
        timeBlock: TaskTimeBlock?,
        minutesBefore: Int,
        calendar: Calendar
    ) -> Date? {
        let startMinute = timeBlock?.startMinute ?? allDayAnchorMinute
        let anchor = TaskEventSchedulePolicy.dateTime(
            on: day,
            minute: startMinute,
            calendar: calendar
        )
        return calendar.date(byAdding: .minute, value: -minutesBefore, to: anchor)
    }
}

enum TaskRepeatPolicy {
    static let options: [TaskRepeatOption] = [
        TaskRepeatOption(rule: nil),
        TaskRepeatOption(rule: .daily),
        TaskRepeatOption(rule: .weekly),
        TaskRepeatOption(rule: .monthly),
        TaskRepeatOption(rule: .yearly),
    ]

    static func title(for rule: TaskRepeatRule?) -> String {
        switch rule {
        case nil:
            return "无"
        case .daily:
            return "每天"
        case .weekly:
            return "每周"
        case .monthly:
            return "每月"
        case .yearly:
            return "每年"
        case let .every(interval, unit):
            return "每 \(interval) \(unit.title)"
        }
    }
}

enum TaskTravelPolicy {
    static let options: [TaskTravelOption] = [
        TaskTravelOption(minutesBefore: nil),
        TaskTravelOption(minutesBefore: 5),
        TaskTravelOption(minutesBefore: 15),
        TaskTravelOption(minutesBefore: 30),
        TaskTravelOption(minutesBefore: 60),
        TaskTravelOption(minutesBefore: 120),
    ]

    static func title(for minutes: Int?) -> String {
        switch minutes {
        case nil:
            return "无"
        case 5:
            return "5 分钟"
        case 15:
            return "15 分钟"
        case 30:
            return "30 分钟"
        case 60:
            return "1 小时"
        case 120:
            return "2 小时"
        case let value?:
            if value < 60 {
                return "\(value) 分钟"
            }
            let hours = value / 60
            let remainder = value % 60
            return remainder == 0 ? "\(hours) 小时" : "\(hours) 小时 \(remainder) 分钟"
        }
    }

    static func notificationBody(for minutes: Int) -> String {
        "该出发了（预留 \(title(for: minutes))）"
    }

    static func fireDate(for task: TaskItem, calendar: Calendar) -> Date? {
        guard let minutes = task.travelMinutesBefore, minutes > 0 else { return nil }
        let dateString = task.plannedOn ?? task.startsOn ?? task.dueDate
        guard let day = KshiftDate.date(from: dateString, calendar: calendar) else { return nil }
        return fireDate(
            day: day,
            timeBlock: task.timeBlock,
            minutesBefore: minutes,
            calendar: calendar
        )
    }

    static func fireDate(for draft: TaskDraft, calendar: Calendar) -> Date? {
        guard let minutes = draft.travelMinutesBefore, minutes > 0 else { return nil }
        let day = draft.plannedDate ?? draft.startDate ?? draft.dueDate
        return fireDate(
            day: day,
            timeBlock: draft.timeBlock,
            minutesBefore: minutes,
            calendar: calendar
        )
    }

    private static func fireDate(
        day: Date,
        timeBlock: TaskTimeBlock?,
        minutesBefore: Int,
        calendar: Calendar
    ) -> Date? {
        let startMinute = timeBlock?.startMinute ?? TaskReminderPolicy.allDayAnchorMinute
        let anchor = TaskEventSchedulePolicy.dateTime(
            on: day,
            minute: startMinute,
            calendar: calendar
        )
        return calendar.date(byAdding: .minute, value: -minutesBefore, to: anchor)
    }
}

@MainActor
final class TaskReminderScheduler {
    static let shared = TaskReminderScheduler()

    private let center = UNUserNotificationCenter.current()
    private let reminderIdentifierPrefix = "kshift.task-reminder."
    private let travelIdentifierPrefix = "kshift.task-travel."

    private init() {}

    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    func sync(tasks: [TaskItem], calendar: Calendar, now: Date = Date()) async {
        let pending = await center.pendingNotificationRequests()
        let existingIDs = pending
            .map(\.identifier)
            .filter {
                $0.hasPrefix(reminderIdentifierPrefix) || $0.hasPrefix(travelIdentifierPrefix)
            }
        if !existingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: existingIDs)
        }

        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        case .denied, .notDetermined:
            return
        @unknown default:
            return
        }

        for task in tasks where task.status != .done {
            let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Kshift 提醒"
                : task.title

            if let minutes = task.reminderMinutesBefore,
               let fireDate = TaskReminderPolicy.fireDate(for: task, calendar: calendar),
               fireDate > now {
                await schedule(
                    identifier: reminderIdentifierPrefix + task.id,
                    title: title,
                    body: TaskReminderPolicy.notificationBody(for: minutes),
                    fireDate: fireDate,
                    calendar: calendar
                )
            }

            if let minutes = task.travelMinutesBefore,
               let fireDate = TaskTravelPolicy.fireDate(for: task, calendar: calendar),
               fireDate > now {
                await schedule(
                    identifier: travelIdentifierPrefix + task.id,
                    title: title,
                    body: TaskTravelPolicy.notificationBody(for: minutes),
                    fireDate: fireDate,
                    calendar: calendar
                )
            }
        }
    }

    private func schedule(
        identifier: String,
        title: String,
        body: String,
        fireDate: Date,
        calendar: Calendar
    ) async {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        components.timeZone = calendar.timeZone
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
        try? await center.add(request)
    }
}
