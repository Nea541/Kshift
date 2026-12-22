import Foundation
import XCTest
@testable import KshiftCore
@testable import KshiftUI

final class CalendarTravelTimeTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_795_000_000)

    func testTimedTravelBlockStartsBeforeEventAndUsesConfiguredDuration() throws {
        let task = makeTask(
            id: "travel-30",
            timeBlock: TaskTimeBlock(startMinute: 9 * 60, durationMinutes: 60),
            travelMinutesBefore: 30
        )
        let segment = PlannerTimedSegment(
            id: "segment",
            task: task,
            date: date,
            dayKey: "2026-12-21",
            visibleStartMinute: 540,
            visibleEndMinute: 600,
            isContinuation: false,
            fullDurationMinutes: 60
        )
        let block = try XCTUnwrap(PlannerCalendarTravelLayout.block(for: segment))
        XCTAssertEqual(block.visibleStartMinute, 510)
        XCTAssertEqual(block.visibleEndMinute, 540)
        XCTAssertEqual(block.configuredDurationMinutes, 30)
        XCTAssertFalse(block.isClipped)
        XCTAssertEqual(block.task.id, task.id)
        XCTAssertEqual(PlannerCalendarTimeLayout.travelLabel(for: task), "30 分钟")
    }

    func testTravelBlockClipsAtMidnightAndSkipsContinuationAndAllDay() throws {
        let task = makeTask(
            id: "travel-clipped",
            timeBlock: TaskTimeBlock(startMinute: 30, durationMinutes: 60),
            travelMinutesBefore: 60
        )
        let segment = PlannerTimedSegment(
            id: "segment",
            task: task,
            date: date,
            dayKey: "2026-12-21",
            visibleStartMinute: 30,
            visibleEndMinute: 90,
            isContinuation: false,
            fullDurationMinutes: 60
        )
        let clipped = try XCTUnwrap(PlannerCalendarTravelLayout.block(for: segment))
        XCTAssertEqual(clipped.visibleStartMinute, 0)
        XCTAssertEqual(clipped.visibleEndMinute, 30)
        XCTAssertTrue(clipped.isClipped)

        let continuation = PlannerTimedSegment(
            id: "continuation",
            task: task,
            date: date,
            dayKey: "2026-12-22",
            visibleStartMinute: 0,
            visibleEndMinute: 30,
            isContinuation: true,
            fullDurationMinutes: 60
        )
        XCTAssertNil(PlannerCalendarTravelLayout.block(for: continuation))

        let allDay = makeTask(
            id: "all-day",
            timeBlock: nil,
            travelMinutesBefore: 30
        )
        let allDaySegment = PlannerTimedSegment(
            id: "all-day-segment",
            task: allDay,
            date: date,
            dayKey: "2026-12-21",
            visibleStartMinute: 540,
            visibleEndMinute: 600,
            isContinuation: false,
            fullDurationMinutes: 60
        )
        XCTAssertNil(PlannerCalendarTravelLayout.block(for: allDaySegment))
    }

    func testTravelLabelIsNilWhenTravelTimeIsUnsetOrZero() {
        XCTAssertNil(PlannerCalendarTimeLayout.travelLabel(for: makeTask(id: "none", timeBlock: nil, travelMinutesBefore: nil)))
        XCTAssertNil(PlannerCalendarTimeLayout.travelLabel(for: makeTask(id: "zero", timeBlock: nil, travelMinutesBefore: 0)))
        XCTAssertEqual(
            PlannerCalendarTimeLayout.travelLabel(for: makeTask(id: "travel-90", timeBlock: nil, travelMinutesBefore: 90)),
            "1 小时 30 分钟"
        )
    }

    private func makeTask(
        id: String,
        timeBlock: TaskTimeBlock?,
        travelMinutesBefore: Int?
    ) -> TaskItem {
        TaskItem(
            id: id,
            projectID: "project",
            title: "Timed event",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-21",
            plannedOn: "2026-12-21",
            position: 1,
            version: 1,
            updatedAt: "",
            updatedBy: "person",
            history: [],
            timeBlock: timeBlock,
            travelMinutesBefore: travelMinutesBefore
        )
    }
}
