import Foundation
import XCTest
@testable import KshiftUI

#if os(macOS)
final class WorkspaceSnapshotToolbarTests: XCTestCase {
  func testSnapshotIsAWindowStatusControlRatherThanSidebarCard() throws {
    let sidebar = try source("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
    let shell = try source("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
    let snapshot = try source("Sources/KshiftUI/Workspace/MacSnapshotStatusControl.swift")

    XCTAssertFalse(sidebar.contains("TimelineSummaryCard"))
    XCTAssertFalse(sidebar.contains("TimelineSummary(model:"))
    XCTAssertTrue(shell.contains("MacSnapshotStatusControl("))
    XCTAssertTrue(shell.contains("compact: titlebarWidth < 860"))
    XCTAssertTrue(snapshot.contains(#"accessibilityIdentifier("workspace-snapshot-status")"#))
    XCTAssertTrue(snapshot.contains("Revision \\(revision)，今日完成 \\(completedCount)/\\(totalCount)"))
  }

  func testPeopleScheduleToolbarUsesAdaptiveSemanticRows() throws {
    let source = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    XCTAssertTrue(source.contains("ViewThatFits(in: .horizontal) {"))
    XCTAssertTrue(source.contains("unifiedMacScheduleToolbar"))
    XCTAssertTrue(source.contains("unifiedRegularScheduleToolbar"))
    XCTAssertTrue(source.contains("unifiedCompactScheduleToolbar"))
    XCTAssertTrue(source.contains("unifiedNarrowScheduleToolbar"))
    XCTAssertTrue(source.contains("singleRowScheduleToolbar"))
    XCTAssertTrue(source.contains("twoRowScheduleToolbar"))
    XCTAssertTrue(source.contains("schedule-navigation-group"))
    XCTAssertTrue(source.contains("schedule-display-group"))
    XCTAssertTrue(source.contains("schedule-utility-group"))
  }

  @MainActor
  func testUnifiedPeopleScheduleToolbarUsesDeterministicWidthModes() {
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 906, isAccessibilitySize: false),
      .regular
    )
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 915, isAccessibilitySize: false),
      .regular
    )
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 713, isAccessibilitySize: false),
      .compact
    )
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 915, isAccessibilitySize: true),
      .compact
    )
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 599, isAccessibilitySize: false),
      .narrow
    )
    XCTAssertEqual(
      PeopleScheduleView.unifiedToolbarLayout(availableWidth: 500, isAccessibilitySize: true),
      .narrow
    )
  }

  func testFullHeightPeopleScheduleOwnsTheOnlyWorkspaceToolbar() throws {
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")

    XCTAssertTrue(root.contains("if model.viewMode != .workList && model.viewMode != .peopleSchedule"))
    XCTAssertTrue(planner.contains("integratesMacWorkspaceToolbar: hidesPlannerHeader"))
    XCTAssertTrue(schedule.contains("else if integratesMacWorkspaceToolbar"))
    XCTAssertTrue(schedule.contains(".accessibilityIdentifier(\"mac-workspace-toolbar\")"))
    XCTAssertTrue(schedule.contains("identifier: \"schedule-primary-group\""))
  }

  private func source(_ relativePath: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
  }
}
#endif
