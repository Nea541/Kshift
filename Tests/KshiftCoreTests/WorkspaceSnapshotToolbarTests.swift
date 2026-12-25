import Foundation
import XCTest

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
    XCTAssertTrue(source.contains("ViewThatFits(in: .horizontal)"))
    XCTAssertTrue(source.contains("twoRowEmbeddedSearchScheduleToolbar"))
    XCTAssertTrue(source.contains("accessibilityEmbeddedSearchScheduleToolbar"))
    XCTAssertTrue(source.contains("embedsWorkspaceSearch"))
    XCTAssertTrue(source.contains("singleRowScheduleToolbar"))
    XCTAssertTrue(source.contains("twoRowScheduleToolbar"))
    XCTAssertTrue(source.contains("schedule-navigation-group"))
    XCTAssertTrue(source.contains("schedule-display-group"))
    XCTAssertTrue(source.contains("schedule-utility-group"))
    XCTAssertFalse(
      source.contains("scheduleCountLabel"),
      "Regular PeopleSchedule toolbar must not render the removed task/person count summary"
    )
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
