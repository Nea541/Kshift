import KshiftCore
@testable import KshiftUI
import KshiftPresentation
import XCTest

final class KshiftAdaptiveLayoutTests: XCTestCase {
  func testMobileBucketsUseDeadlineForOverdueAndRespectTheProjectWeek() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
    calendar.firstWeekday = 2
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30)))
    let days = MobileTaskBucket.Boundaries(now: now, calendar: calendar)
    XCTAssertEqual(days.bucket(start: "2026-12-28", due: "2026-12-29", status: .todo), .overdue)
    XCTAssertEqual(days.bucket(start: "2026-12-28", due: "2027-01-03", status: .todo), .today)
    XCTAssertEqual(days.bucket(start: "", due: "2026-12-31", status: .todo), .tomorrow)
    XCTAssertEqual(days.bucket(start: "2027-01-03", due: "2027-01-03", status: .todo), .thisWeek)
    XCTAssertEqual(days.bucket(start: "2027-01-04", due: "2027-01-04", status: .todo), .later)
    XCTAssertEqual(days.bucket(start: "", due: "", status: .todo), .later)
    XCTAssertEqual(days.bucket(start: "2026-12-01", due: "2026-12-01", status: .done), .completed)
  }

  func testQuickDateMovesTheWholeRangeAcrossDaylightSavingTime() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    func march(_ day: Int) throws -> Date {
      try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: day)))
    }
    var draft = TaskDraft(projectID: "a", assigneeIDs: [], startDate: try march(9),
                          dueDate: try march(11), plannedDate: try march(10))
    draft.moveMobileSchedule(to: try march(8), calendar: calendar)
    XCTAssertEqual(draft.startDate, try march(6))
    XCTAssertEqual(draft.plannedDate, try march(7))
    XCTAssertEqual(draft.dueDate, try march(8))

    let block = TaskTimeBlock(startMinute: 720, durationMinutes: 45)
    draft.timeBlock = block
    draft.moveMobileSchedule(to: try march(10), calendar: calendar)
    XCTAssertEqual(draft.startDate, try march(9))
    XCTAssertEqual(draft.plannedDate, try march(10))
    XCTAssertEqual(draft.dueDate, try march(11))
    XCTAssertEqual(draft.timeBlock, block)
  }

  func testModeIsDesktopByDefault() {
    let state = KshiftAdaptiveLayoutState()

    XCTAssertEqual(state.mode, .desktop)
    XCTAssertFalse(state.mode.usesCompactLayout)
  }

  func testEnteringMobileUsesInclusive768Threshold() {
    var state = KshiftAdaptiveLayoutState(mode: .desktop)

    let atThreshold = state.update(width: 768)

    XCTAssertTrue(atThreshold.didChange)
    XCTAssertEqual(atThreshold.previousMode, .desktop)
    XCTAssertEqual(atThreshold.currentMode, .mobile)
    XCTAssertEqual(state.mode, .mobile)
  }

  func testHysteresisKeepsCurrentModeBetween769And799() {
    var desktop = KshiftAdaptiveLayoutState(mode: .desktop)
    for width in [799.0, 780.0, 769.0] {
      let transition = desktop.update(width: width)
      XCTAssertFalse(transition.didChange, "desktop must not enter mobile at \(width)")
      XCTAssertEqual(desktop.mode, .desktop)
    }

    var mobile = KshiftAdaptiveLayoutState(mode: .mobile)
    for width in [769.0, 780.0, 799.0] {
      let transition = mobile.update(width: width)
      XCTAssertFalse(transition.didChange, "mobile must not return to desktop at \(width)")
      XCTAssertEqual(mobile.mode, .mobile)
    }
  }

  func testExitToDesktopUsesInclusive800Threshold() {
    var state = KshiftAdaptiveLayoutState(mode: .mobile)

    let transition = state.update(width: 800)

    XCTAssertTrue(transition.didChange)
    XCTAssertEqual(transition.previousMode, .mobile)
    XCTAssertEqual(transition.currentMode, .desktop)
    XCTAssertEqual(state.mode, .desktop)
  }

  func testResolvedModeDoesNotMutateStoredMode() {
    let state = KshiftAdaptiveLayoutState(mode: .desktop)

    XCTAssertEqual(state.resolvedMode(forWidth: 402), .mobile)
    XCTAssertEqual(state.mode, .desktop)
  }

  func testSystemCompactTraitOverridesWideLandscapeWidth() {
    var state = KshiftAdaptiveLayoutState(mode: .desktop)

    let transition = state.update(width: 900, systemCompactOverride: true)

    XCTAssertTrue(transition.didChange)
    XCTAssertEqual(transition.currentMode, .mobile)
    XCTAssertEqual(state.resolvedMode(forWidth: 1_200, systemCompactOverride: true), .mobile)
  }

  func testStandardMobileViewportAndHeightClamp() {
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.enterMobileMaximumWidth, 768)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth, 800)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.hysteresisWidthRange, 769...799)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.standardMobileViewport.width, 402)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.standardMobileViewport.height, 874)

    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 1_000),
      KshiftViewportSize(width: 402, height: 874)
    )
    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 720),
      KshiftViewportSize(width: 402, height: 720)
    )
    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 200),
      KshiftViewportSize(width: 402, height: 480)
    )
  }

  func testStateContractClassifiesRetainedAndResettableState() {
    XCTAssertEqual(
      Set(KshiftAdaptiveLayoutTransition.retainedState),
      ["route", "formDraft", "scrollAnchor"]
    )
    XCTAssertEqual(
      Set(KshiftAdaptiveLayoutTransition.resettableState),
      ["popover", "temporaryMenu", "unpinnedSidebar"]
    )
  }
}
