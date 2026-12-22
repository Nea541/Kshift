import Foundation
import XCTest
@testable import KshiftCore
@testable import KshiftUI

final class TaskReminderTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        return calendar
    }

    func testReminderOptionsExposeOffsetsAndTitles() {
        XCTAssertEqual(
            TaskReminderPolicy.options.map(\.title),
            [
                "不提醒",
                "开始时",
                "提前 5 分钟",
                "提前 15 分钟",
                "提前 30 分钟",
                "提前 1 小时",
                "提前 2 小时",
                "提前 1 天",
            ]
        )
        XCTAssertEqual(TaskReminderPolicy.notificationBody(for: 0), "任务开始时提醒")
        XCTAssertEqual(TaskReminderPolicy.notificationBody(for: 15), "提前 15 分钟提醒")
    }

    func testTimedTaskReminderAnchorsToTimeBlockStart() throws {
        let task = TaskItem(
            id: "timed-reminder",
            projectID: "project",
            title: "Timed reminder",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-24",
            plannedOn: "2026-12-24",
            position: 1,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            timeBlock: TaskTimeBlock(startMinute: 23 * 60, durationMinutes: 60),
            reminderMinutesBefore: 30
        )
        let fireDate = try XCTUnwrap(TaskReminderPolicy.fireDate(for: task, calendar: calendar))
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 24)
        XCTAssertEqual(components.hour, 22)
        XCTAssertEqual(components.minute, 30)
    }

    func testAllDayTaskReminderAnchorsToProjectLocalNineAM() throws {
        let task = TaskItem(
            id: "all-day-reminder",
            projectID: "project",
            title: "All-day reminder",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-24",
            plannedOn: "2026-12-24",
            position: 1,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            reminderMinutesBefore: 1_440
        )
        let fireDate = try XCTUnwrap(TaskReminderPolicy.fireDate(for: task, calendar: calendar))
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 23)
        XCTAssertEqual(components.hour, 9)
        XCTAssertEqual(components.minute, 0)
    }

    func testDraftReminderFollowsBothTimedAndAllDayAnchors() throws {
        let day = try XCTUnwrap(KshiftDate.date(from: "2026-12-24", calendar: calendar))
        var draft = TaskDraft(
            projectID: "project",
            assigneeIDs: [],
            dueDate: day,
            plannedDate: day,
            timeBlock: TaskTimeBlock(startMinute: 9 * 60, durationMinutes: 60),
            reminderMinutesBefore: 15
        )
        let timed = try XCTUnwrap(TaskReminderPolicy.fireDate(for: draft, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: timed), 8)
        XCTAssertEqual(calendar.component(.minute, from: timed), 45)

        draft.timeBlock = nil
        draft.reminderMinutesBefore = 60
        let allDay = try XCTUnwrap(TaskReminderPolicy.fireDate(for: draft, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: allDay), 8)
        XCTAssertEqual(calendar.component(.minute, from: allDay), 0)
    }

    func testTaskItemDecodesMissingReminderAsNilAndRoundTripsPresentValue() throws {
        let original = TaskItem(
            id: "codable-reminder",
            projectID: "project",
            title: "Codable reminder",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-24",
            plannedOn: "2026-12-24",
            position: 1,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            reminderMinutesBefore: 15
        )
        let encoded = try JSONEncoder().encode(original)
        let roundTripped = try JSONDecoder().decode(TaskItem.self, from: encoded)
        XCTAssertEqual(roundTripped.reminderMinutesBefore, 15)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "reminder_minutes_before")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacyTask = try JSONDecoder().decode(TaskItem.self, from: legacyData)
        XCTAssertNil(legacyTask.reminderMinutesBefore)
    }
}
