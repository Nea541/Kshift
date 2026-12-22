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
                "无",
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

    func testRepeatTravelAndAlertOptionsUseExpectedTitles() {
        XCTAssertEqual(
            TaskRepeatPolicy.options.map(\.title),
            ["无", "每天", "每周", "每月", "每年"]
        )
        XCTAssertEqual(
            TaskTravelPolicy.options.map(\.title),
            ["无", "5 分钟", "15 分钟", "30 分钟", "1 小时", "2 小时"]
        )
        XCTAssertEqual(TaskRepeatPolicy.title(for: nil), "无")
        XCTAssertEqual(TaskTravelPolicy.title(for: nil), "无")
        XCTAssertEqual(TaskReminderPolicy.title(for: nil), "无")
        XCTAssertEqual(
            TaskRepeatPolicy.title(for: .every(interval: 2, unit: .week)),
            "每 2 周"
        )
        XCTAssertEqual(TaskTravelPolicy.title(for: 45), "45 分钟")
        XCTAssertEqual(TaskReminderPolicy.compactTitle(for: 0), "开始时")
        XCTAssertEqual(TaskReminderPolicy.compactTitle(for: 30), "30 分钟")
        XCTAssertEqual(TaskReminderPolicy.compactTitle(for: 1_440), "1 天")
        XCTAssertEqual(TaskReminderPolicy.compactTitle(for: 45), "45 分钟")
        XCTAssertEqual(
            TaskTravelPolicy.notificationBody(for: 30),
            "该出发了（预留 30 分钟）"
        )
    }

    func testRepeatDateAdvanceClampsMonthEndAndLeapDay() throws {
        let january31 = try XCTUnwrap(KshiftDate.date(from: "2026-01-31", calendar: calendar))
        let february28 = try XCTUnwrap(KshiftDate.date(from: "2026-02-28", calendar: calendar))
        let leapDay = try XCTUnwrap(KshiftDate.date(from: "2028-02-29", calendar: calendar))
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(TaskRepeatRule.monthly.nextDate(after: january31, calendar: calendar)), calendar: calendar),
            "2026-02-28"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(TaskRepeatRule.daily.nextDate(after: january31, calendar: calendar)), calendar: calendar),
            "2026-02-01"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(TaskRepeatRule.weekly.nextDate(after: february28, calendar: calendar)), calendar: calendar),
            "2026-03-07"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(TaskRepeatRule.yearly.nextDate(after: leapDay, calendar: calendar)), calendar: calendar),
            "2029-02-28"
        )
    }

    func testCustomRepeatRuleSerializesAndAdvancesByInterval() throws {
        let rule = try XCTUnwrap(TaskRepeatRule(wireValue: "every:2:week"))
        XCTAssertEqual(rule, .every(interval: 2, unit: .week))
        XCTAssertEqual(rule.wireValue, "every:2:week")
        XCTAssertTrue(rule.isCustom)
        XCTAssertEqual(
            TaskRepeatRule(wireValue: "every:1:month"),
            .monthly
        )
        XCTAssertNil(TaskRepeatRule(wireValue: "every:0:day"))
        XCTAssertNil(TaskRepeatRule(wireValue: "every:01:week"))
        XCTAssertNil(TaskRepeatRule(wireValue: "every:100:week"))
        XCTAssertNil(TaskRepeatRule(wireValue: "every:2:fortnight"))

        let start = try XCTUnwrap(KshiftDate.date(from: "2026-12-24", calendar: calendar))
        let next = try XCTUnwrap(rule.nextDate(after: start, calendar: calendar))
        XCTAssertEqual(
            KshiftDate.isoString(from: next, calendar: calendar),
            "2027-01-07"
        )
        let threeMonths = TaskRepeatRule.every(interval: 3, unit: .month)
        XCTAssertEqual(threeMonths.wireValue, "every:3:month")
        let encoded = try JSONEncoder().encode(threeMonths)
        XCTAssertEqual(try JSONDecoder().decode(TaskRepeatRule.self, from: encoded), threeMonths)
    }

    func testTravelTimeUsesSameEventAnchorAsReminder() throws {
        let task = TaskItem(
            id: "travel-time",
            projectID: "project",
            title: "Leave for launch",
            notes: "",
            status: .todo,
            priority: .high,
            assigneeIDs: [],
            dueDate: "2026-12-24",
            plannedOn: "2026-12-24",
            position: 1,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            timeBlock: TaskTimeBlock(startMinute: 9 * 60, durationMinutes: 60),
            reminderMinutesBefore: 15,
            repeatRule: .every(interval: 2, unit: .week),
            travelMinutesBefore: 30
        )
        let alert = try XCTUnwrap(TaskReminderPolicy.fireDate(for: task, calendar: calendar))
        let travel = try XCTUnwrap(TaskTravelPolicy.fireDate(for: task, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: alert), 8)
        XCTAssertEqual(calendar.component(.minute, from: alert), 45)
        XCTAssertEqual(calendar.component(.hour, from: travel), 8)
        XCTAssertEqual(calendar.component(.minute, from: travel), 30)

        let allDay = TaskItem(
            id: "travel-all-day",
            projectID: "project",
            title: "All-day trip",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-25",
            plannedOn: "2026-12-25",
            position: 2,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            travelMinutesBefore: 60
        )
        let allDayTravel = try XCTUnwrap(TaskTravelPolicy.fireDate(for: allDay, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: allDayTravel), 8)
        XCTAssertEqual(calendar.component(.minute, from: allDayTravel), 0)
    }

    func testTaskItemDecodesMissingRepeatAndTravelAndRoundTripsPresentValues() throws {
        let original = TaskItem(
            id: "repeat-travel",
            projectID: "project",
            title: "Repeat and travel",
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
            reminderMinutesBefore: 15,
            repeatRule: .every(interval: 3, unit: .month),
            travelMinutesBefore: 30
        )
        let encoded = try JSONEncoder().encode(original)
        let roundTripped = try JSONDecoder().decode(TaskItem.self, from: encoded)
        XCTAssertEqual(roundTripped.repeatRule, .every(interval: 3, unit: .month))
        XCTAssertEqual(roundTripped.travelMinutesBefore, 30)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "repeat_rule")
        object.removeValue(forKey: "travel_minutes_before")
        let legacyTask = try JSONDecoder().decode(
            TaskItem.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertNil(legacyTask.repeatRule)
        XCTAssertNil(legacyTask.travelMinutesBefore)
    }

    func testDemoClientCompletingRepeatedTaskCreatesOneNextOccurrence() async throws {
        let client = DemoKshiftClient()
        let projects = try await client.projects()
        let project = try XCTUnwrap(projects.first)
        let initial = try await client.snapshot(projectID: project.id)
        let create = CreateTaskCommand(
            title: "Biweekly recurring commute",
            notes: "Bring badge",
            status: .todo,
            priority: .high,
            assigneeIDs: ["person-mia"],
            dueDate: "2026-12-25",
            startDate: "2026-12-23",
            plannedDate: "2026-12-24",
            tags: ["routine"],
            timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 60),
            reminderMinutesBefore: 15,
            repeatRule: .every(interval: 2, unit: .week),
            travelMinutesBefore: 30
        )
        let createdResponse = try await client.execute(
            projectID: project.id,
            envelope: CommandEnvelope(
                expectedRevision: initial.project.revision,
                actorID: client.actorID,
                command: .create(create)
            )
        )
        let createdSnapshot = try XCTUnwrap(createdResponse.snapshot)
        let task = try XCTUnwrap(createdSnapshot.tasks.first {
            $0.title == "Biweekly recurring commute"
        })
        XCTAssertEqual(task.repeatRule, .every(interval: 2, unit: .week))
        XCTAssertEqual(task.travelMinutesBefore, 30)

        func statusCommand(_ status: TaskStatus, version: UInt64) -> UpdateTaskCommand {
            UpdateTaskCommand(
                taskID: task.id,
                expectedTaskVersion: version,
                title: task.title,
                notes: task.notes,
                status: status,
                priority: task.priority,
                assigneeIDs: task.assigneeIDs,
                dueDate: task.dueDate,
                position: task.position,
                startDate: task.startsOn,
                plannedDate: task.plannedOn,
                tags: task.tags,
                parentTaskID: task.parentID,
                dependencyTaskIDs: task.dependencyTaskIDs,
                timeBlock: task.timeBlock,
                reminderMinutesBefore: task.reminderMinutesBefore,
                repeatRule: task.repeatRule,
                travelMinutesBefore: task.travelMinutesBefore
            )
        }

        let completedResponse = try await client.execute(
            projectID: project.id,
            envelope: CommandEnvelope(
                expectedRevision: createdSnapshot.project.revision,
                actorID: client.actorID,
                command: .update(statusCommand(.done, version: task.version))
            )
        )
        let completedSnapshot = try XCTUnwrap(completedResponse.snapshot)
        let occurrences = completedSnapshot.tasks.filter {
            $0.title == "Biweekly recurring commute"
        }
        XCTAssertEqual(occurrences.count, 2)
        let next = try XCTUnwrap(occurrences.first { $0.id != task.id })
        XCTAssertEqual(next.status, .todo)
        XCTAssertEqual(next.plannedOn, "2027-01-07")
        XCTAssertEqual(next.startsOn, "2027-01-06")
        XCTAssertEqual(next.dueDate, "2027-01-08")
        XCTAssertEqual(next.repeatRule, .every(interval: 2, unit: .week))
        XCTAssertEqual(next.travelMinutesBefore, 30)
        XCTAssertEqual(next.reminderMinutesBefore, 15)
        XCTAssertEqual(next.timeBlock, task.timeBlock)
        XCTAssertEqual(next.tags, ["routine"])

        let reopenedResponse = try await client.execute(
            projectID: project.id,
            envelope: CommandEnvelope(
                expectedRevision: completedSnapshot.project.revision,
                actorID: client.actorID,
                command: .update(statusCommand(.todo, version: 2))
            )
        )
        let reopenedSnapshot = try XCTUnwrap(reopenedResponse.snapshot)
        let completedAgain = try await client.execute(
            projectID: project.id,
            envelope: CommandEnvelope(
                expectedRevision: reopenedSnapshot.project.revision,
                actorID: client.actorID,
                command: .update(statusCommand(.done, version: 3))
            )
        )
        let finalOccurrences = try XCTUnwrap(completedAgain.snapshot).tasks.filter {
            $0.title == "Biweekly recurring commute"
        }
        XCTAssertEqual(finalOccurrences.count, 2)
    }
}
