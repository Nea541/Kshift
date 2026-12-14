import Foundation
import XCTest

#if os(macOS)
final class ToolbarCompositionTests: XCTestCase {
  func testSharedToolbarPrimitiveUsesNativeGlassGrouping() throws {
    let source = try source("Sources/KshiftUI/Styles/KshiftGlassStyle.swift")
    for marker in [
      "public enum KshiftToolbarGroupRole",
      "case navigation",
      "case display",
      "case utility",
      "case primary",
      "GlassEffectContainer(spacing: groupSpacing)",
      "glassEffect(glass, in: shape)",
      ".glassEffectID(id, in: namespace)",
      "kshiftToolbarGroupRole",
    ] {
      XCTAssertTrue(source.contains(marker), "Missing toolbar grouping marker: \(marker)")
    }
  }

  func testSurfaceOwningControlsUsePlainGroups() throws {
    let primitive = try source("Sources/KshiftUI/Styles/KshiftGlassStyle.swift")
    XCTAssertTrue(primitive.contains("public enum KshiftToolbarGroupSurface"))
    XCTAssertTrue(primitive.contains("case plain"))
    XCTAssertTrue(primitive.contains("surface: KshiftToolbarGroupSurface = .glass"))

    let workList = try source("Sources/KshiftUI/WorkList/WorkListView.swift")
    XCTAssertEqual(workList.components(separatedBy: "surface: .plain").count - 1, 2)
    XCTAssertTrue(workList.contains("identifier: \"work-list-layout-group\""))
    XCTAssertTrue(workList.contains("identifier: \"work-list-scope-group\""))

    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    XCTAssertTrue(schedule.contains("surface: .plain"))
    XCTAssertTrue(schedule.contains("identifier: \"schedule-display-group\""))

    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    XCTAssertTrue(planner.contains("surface: .plain"))
    XCTAssertTrue(planner.contains("identifier: \"planner-display-group\""))
  }

  func testNavigationScenesComposeSemanticGroupsInStableOrder() throws {
    let expectations: [(String, [String])] = [
      (
        "Sources/KshiftUI/KshiftRootView.swift",
        [
          #"role: .navigation"#,
          #"role: .utility"#,
          #"role: .primary"#,
          #"ToolbarSpacer(.fixed)"#,
          #"mac-workspace-navigation-group"#,
          #"mac-workspace-utility-group"#,
          #"mac-workspace-primary-group"#,
        ]
      ),
      (
        "Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift",
        [
          #"role: .navigation"#,
          #"role: .display"#,
          #"role: .utility"#,
          #"schedule-navigation-group"#,
          #"schedule-display-group"#,
          #"schedule-utility-group"#,
        ]
      ),
      (
        "Sources/KshiftUI/WorkList/WorkListView.swift",
        [
          #"role: .display"#,
          #"role: .utility"#,
          #"role: .primary"#,
          #"work-list-layout-group"#,
          #"work-list-filter-group"#,
          #"work-list-primary-group"#,
        ]
      ),
      (
        "Sources/KshiftUI/PlannerView.swift",
        [
          #"role: .navigation"#,
          #"role: .display"#,
          #"role: .utility"#,
          #"planner-navigation-group"#,
          #"planner-display-group"#,
          #"planner-utility-group"#,
        ]
      ),
    ]

    for (path, markers) in expectations {
      let source = try source(path)
      for marker in markers {
        XCTAssertTrue(source.contains(marker), "\(path) is missing \(marker)")
      }
    }
  }

  func testToolbarDoesNotReintroducePerButtonContainersOrMultipleProminentActions() throws {
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    XCTAssertEqual(root.components(separatedBy: "ToolbarItemGroup(placement: .primaryAction)").count - 1, 2)
    XCTAssertEqual(root.components(separatedBy: "ToolbarSpacer(.fixed)").count - 1, 2)

    let workList = try source("Sources/KshiftUI/WorkList/WorkListView.swift")
    XCTAssertFalse(workList.contains("toolbarActions"))
    XCTAssertEqual(workList.components(separatedBy: "role: .primary").count - 1, 1)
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
