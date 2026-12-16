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

  func testMacOSChoiceControlsUseSingleLayerMenuCapsules() throws {
    let workList = try source("Sources/KshiftUI/WorkList/WorkListView.swift")
    XCTAssertEqual(workList.components(separatedBy: "surface: .plain").count - 1, 2)
    for marker in [
      "if model.platformCapabilities.platform == .macOS",
      "layoutMenu",
      "sourceScopeMenu",
      "layoutPicker",
      "sourceScopePicker",
      ".menuStyle(.button)",
      ".buttonStyle(KshiftCompactGlassButtonStyle())",
      ".accessibilityElement(children: .ignore)",
      ".accessibilityLabel(title)",
      "identifier: \"work-list-layout-group\"",
      "identifier: \"work-list-scope-group\"",
      "\"work-list-layout-picker\"",
      "\"work-list-source-scope\"",
      "session.query.layout == layout",
      "sourceScope == scope",
    ] {
      XCTAssertTrue(workList.contains(marker), "Missing Work List single-layer menu marker: \(marker)")
    }
    XCTAssertTrue(workList.contains(".pickerStyle(.segmented)"), "iOS must keep native segmented controls")

    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    for marker in [
      "if model.platformCapabilities.platform == .macOS",
      "schedulePresentationMenu",
      "schedulePeriodMenu",
      "scheduleDensityMenu",
      ".accessibilityElement(children: .ignore)",
      ".accessibilityLabel(title)",
      "identifier: \"schedule-display-group\"",
      "\"schedule-presentation\"",
      "\"schedule-period\"",
      "\"schedule-density\"",
      "model.schedulePresentation == presentation",
      "model.schedulePeriod == period",
      "model.scheduleDensity == density",
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing People Schedule single-layer menu marker: \(marker)")
    }
    XCTAssertTrue(schedule.contains("surface: .plain"), "The iOS branch must keep native segmented controls as a plain group")
    XCTAssertTrue(schedule.contains(".pickerStyle(.segmented)"))
  }

  func testMarkdownEditorUsesSingleSurfaceGroupedToolbarAndNativeModeControl() throws {
    let editor = try source("Sources/KshiftUI/Markdown/MarkdownEditorView.swift")
    for marker in [
      "enum MarkdownModeControlStyle",
      "case menu",
      "case segmented",
      "characterCount: showsHeader || text.isEmpty ? nil : text.count",
      "private static let commandGroups",
      "[.bold, .italic, .strikethrough, .inlineCode]",
      "[.heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote]",
      "[.link]",
      "Color.primary.opacity(0.78)",
      "shouldShowSourcePlaceholder(for text: String, isFocused: Bool) -> Bool",
      "shouldShowLivePlaceholder(for text: String, isFocused: Bool) -> Bool",
      "输入描述，或使用工具栏添加格式",
    ] {
      XCTAssertTrue(editor.contains(marker), "Missing Markdown editor refinement marker: \(marker)")
    }
    XCTAssertEqual(editor.components(separatedBy: ".primary.opacity(0.035)").count - 1, 0)

    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    XCTAssertTrue(taskEditor.contains("model.platformCapabilities.platform == .macOS ? .menu : .segmented"))
    XCTAssertTrue(taskEditor.contains("showsBackground: false"))
  }

  func testMarkdownToolbarExposesTodoAndOrderedTodoCommands() throws {
    let editor = try source("Sources/KshiftUI/Markdown/MarkdownEditorView.swift")
    let livePreview = try source("Sources/KshiftUI/Markdown/MarkdownLivePreview.swift")
    for marker in [
      "case todoList",
      "case orderedTodoList",
      "case .todoList: \"待办事项\"",
      "case .orderedTodoList: \"有序待办\"",
      "markdown-format-\\(rawValue)",
      "(.todoList, .todo)",
      "(.orderedTodoList, .orderedTodo)",
    ] {
      XCTAssertTrue(livePreview.contains(marker), "Missing TODO Markdown marker: \(marker)")
    }
    for marker in [
      "[.heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote]",
      "private func formatIcon(_ command: MarkdownFormattingCommand)",
      "Image(systemName: \"checklist\")",
      "Image(systemName: \"list.number\")",
      "Image(systemName: \"checkmark.square.fill\")",
      "case let .todo(checked, text):",
      "case let .orderedTodo(number, checked, text):",
      "taskCheckbox(checked: checked)",
    ] {
      XCTAssertTrue(editor.contains(marker), "Missing TODO toolbar or renderer marker: \(marker)")
    }
  }

  func testMacExpandedSidebarToggleSitsAtTrailingEdge() throws {
    let shell = try source("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
    for marker in [
      "Spacer(minLength: 0)",
      "sidebarToggleButton",
      ".padding(.trailing, 8)",
      ".accessibilityIdentifier(\"mac-sidebar-toggle\")",
    ] {
      XCTAssertTrue(shell.contains(marker), "Missing trailing sidebar toggle marker: \(marker)")
    }
    let fixedSequence = "sidebarToggleButton\n\n                Spacer(minLength: 0)"
    XCTAssertFalse(shell.contains(fixedSequence), "Expanded sidebar toggle must not precede the trailing Spacer")
  }

  func testWorkListUsesSingleRowUntilTrueCompactOrAccessibilityWidth() throws {
    let workList = try source("Sources/KshiftUI/WorkList/WorkListView.swift")
    for marker in [
      "static let compactContentWidthThreshold: CGFloat = 860",
      "static let regularSearchMinWidth: CGFloat = 160",
      "static let regularSearchIdealWidth: CGFloat = 260",
      "static let regularSearchMaxWidth: CGFloat = 360",
      "horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize",
      "availableWidth < WorkListToolbarMetrics.compactContentWidthThreshold",
      "maxWidth: WorkListToolbarMetrics.regularSearchMaxWidth",
      "Spacer(minLength: 8)",
    ] {
      XCTAssertTrue(workList.contains(marker), "Missing regular Work List toolbar marker: \(marker)")
    }
    XCTAssertFalse(workList.contains("availableWidth < 1_000"))
  }

  func testMacFullHeightSidebarProjectSwitcherUsesCompactAlignedRow() throws {
    let sidebar = try source("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
    XCTAssertTrue(sidebar.contains("style: .macSidebar"))
    XCTAssertFalse(sidebar.contains(".padding(.vertical, 8)"))

    let switcher = try source("Sources/KshiftUI/Workspace/ProjectSwitcherView.swift")
    for marker in [
      "case macSidebar",
      ".frame(width: 8, height: 8)",
      ".frame(width: 20, height: 20)",
      ".padding(.horizontal, 10)",
      ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)",
      ".accessibilityValue(projectSubtitle)",
      ".modifier(ProjectSwitcherOptionalHelp(text: style == .macSidebar ? projectSubtitle : nil))",
      "minHeight: 44",
    ] {
      XCTAssertTrue(switcher.contains(marker), "Missing compact macOS project switcher marker: \(marker)")
    }
    XCTAssertTrue(switcher.contains("Text(projectSubtitle)"), "iPad/regular sidebar must retain its subtitle")
  }

  func testBareButtonGroupsRetainSharedGlassSurface() throws {
    let primitive = try source("Sources/KshiftUI/Styles/KshiftGlassStyle.swift")
    XCTAssertTrue(primitive.contains("public enum KshiftToolbarGroupSurface"))
    XCTAssertTrue(primitive.contains("case plain"))
    XCTAssertTrue(primitive.contains("surface: KshiftToolbarGroupSurface = .glass"))
    XCTAssertTrue(primitive.contains("if groupRole == nil"))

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
