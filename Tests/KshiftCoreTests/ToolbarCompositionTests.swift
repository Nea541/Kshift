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

  func testPeopleScheduleUnifiedToolbarMergesGlobalChromeAndOverflow() throws {
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")

    XCTAssertTrue(root.contains("model.viewMode != .workList && model.viewMode != .peopleSchedule"))
    XCTAssertTrue(root.contains("struct WorkspaceSearchField"))
    XCTAssertTrue(root.contains("struct WorkspacePrimaryNewTaskButton"))
    XCTAssertTrue(root.contains("case nativeProminent"))
    XCTAssertTrue(root.contains("RoundedRectangle(cornerRadius: 7, style: .continuous)"))
    XCTAssertTrue(root.contains("workspace-search-field"))
    XCTAssertTrue(root.contains("Label(\"新建\", systemImage: \"plus\")"))
    XCTAssertTrue(root.contains(".help(\"在当前项目中新建任务\")"))
    XCTAssertTrue(planner.contains("integratesMacWorkspaceToolbar: hidesPlannerHeader"))

    let requiredMarkers = [
      "private var unifiedMacScheduleToolbar",
      "private var unifiedRegularScheduleToolbar",
      "private var unifiedCompactScheduleToolbar",
      "private var unifiedNarrowScheduleToolbar",
      "private var scheduleMacNavigationGroup",
      "private var scheduleMacViewGroup",
      "private var scheduleMacPresentationPicker",
      "private var scheduleMacPeriodPicker",
      "private var scheduleMacDensityPicker",
      "private var scheduleUnifiedSearchField",
      "private var scheduleUnifiedUtilityGroup",
      "private func scheduleMoreMenu",
      "private var schedulePrimaryGroup",
      "schedule-utility-group",
      "schedule-primary-group",
      "mac-workspace-toolbar",
      "schedule-presentation",
      "schedule-period",
      "schedule-density",
      "schedule-count-label",
      "schedule-overflow",
      "mac-workspace-refresh-button",
      "schedule-settings",
      "schedule-project-audit",
      "WorkspacePrimaryNewTaskButton(",
      "presentation: .nativeProminent",
      "Text(\"密度\")",
      ".pickerStyle(.segmented)",
      ".pickerStyle(.menu)",
      ".labelStyle(.iconOnly)",
      ".help(\"展示方式：\\(model.schedulePresentation.title)\")",
      "WorkspaceSearchField(text: $model.searchText)",
      "mac-workspace-search-group",
      "surface: .plain",
      ".background(.bar)",
      ".help(\"回到项目今天\")",
      ".help(\"排序任务\")",
      ".help(\"筛选任务\")",
      ".accessibilityValue(model.filter.isActive ? \"已启用\" : \"未启用\")",
      "ScheduleMacToolbarTextButton(",
      "systemImage: \"calendar\"",
      ".foregroundStyle(.secondary)",
    ]
    for marker in requiredMarkers {
      XCTAssertTrue(schedule.contains(marker), "Missing unified People Schedule toolbar marker: \(marker)")
    }
    XCTAssertFalse(schedule.contains("schedule-display-options"))
    XCTAssertFalse(schedule.contains("scheduleDisplaySummaryTitle"))
    XCTAssertFalse(schedule.contains("scheduleUnifiedDisplayMenu"))
    XCTAssertFalse(schedule.contains("#if os("), "Shared KshiftUI must not introduce platform conditionals")
    XCTAssertFalse(schedule.contains("import AppKit"), "Shared KshiftUI must not import AppKit")
    XCTAssertFalse(schedule.contains("scheduleDisplaySummaryTitle"))

    guard let unifiedStart = schedule.range(of: "private var unifiedMacScheduleToolbar")?.lowerBound,
          let unifiedEnd = schedule.range(of: "private var regularScheduleToolbar")?.lowerBound else {
      return XCTFail("Missing unified macOS People Schedule toolbar")
    }
    let unified = String(schedule[unifiedStart..<unifiedEnd])
    XCTAssertFalse(unified.contains("KshiftToolbarGlassRow"), "The unified toolbar must not merge groups into glass pills")
    XCTAssertFalse(unified.contains("surface: .glass"), "The unified toolbar must use plain semantic groups")
    XCTAssertFalse(unified.contains("KshiftCompactGlassButtonStyle"), "The unified toolbar must not use glass capsule buttons")
    XCTAssertFalse(unified.contains("schedule-display-options"), "View dimensions must stay separate native controls")

    guard let regularStart = schedule.range(of: "private var unifiedRegularScheduleToolbar")?.lowerBound,
          let regularEnd = schedule.range(of: "private var unifiedCompactScheduleToolbar")?.lowerBound else {
      return XCTFail("Missing unified regular/compact toolbar definitions")
    }
    let regular = String(schedule[regularStart..<regularEnd])
    var cursor = regular.startIndex
    for marker in [
      "scheduleMacNavigationGroup",
      "scheduleMacViewGroup",
      "scheduleCountLabel",
      "scheduleUnifiedSearchField",
      "scheduleUnifiedUtilityGroup",
      "schedulePrimaryGroup",
    ] {
      guard let range = regular.range(of: marker) else {
        return XCTFail("Missing unified toolbar group: \(marker)")
      }
      XCTAssertGreaterThanOrEqual(range.lowerBound, cursor, "\(marker) is out of HIG group order")
      cursor = range.lowerBound
    }

    let moreStart = try XCTUnwrap(schedule.range(of: "private func scheduleMoreMenu")?.lowerBound)
    let moreEnd = try XCTUnwrap(schedule.range(of: "private var schedulePrimaryGroup")?.lowerBound)
    let more = String(schedule[moreStart..<moreEnd])
    for marker in [
      "if includesSecondaryControls",
      "Picker(\"排序\"",
      "Button {\n                    isShowingFilters = true",
      "Picker(\"显示密度\"",
      "mac-workspace-refresh-button",
      "schedule-settings",
      "schedule-project-audit",
      "schedule-overflow",
    ] {
      XCTAssertTrue(more.contains(marker), "Overflow menu is missing \(marker)")
    }
  }

  func testScheduleMatrixUsesDensityMetricsAndOverflowAccess() throws {
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    for marker in [
      "ScheduleTaskMetrics.matrixRowHeight(",
      "ScheduleTaskMetrics.matrixTaskPartition(",
      "ScheduleTaskMetrics.matrixTaskRowHeight(",
      "private var overflowTaskMenu: some View",
      #"schedule-matrix-add-\(row.id)-\(dayIdentifier)"#,
      #"schedule-matrix-overflow-\(row.id)-\(dayIdentifier)"#,
      "taskPartition.overflow",
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing compact matrix marker: \(marker)")
    }
    XCTAssertFalse(
      schedule.contains("max(84 * typeScale, ScheduleTaskMetrics.hitHeight + 16)"),
      "The matrix must not keep the legacy fixed 84pt row height"
    )
  }

  func testMarkdownEditorUsesNeutralSurfaceCompactToolbarAndChineseModeControl() throws {
    let editor = try source("Sources/KshiftUI/Markdown/MarkdownEditorView.swift")
    for marker in [
      "enum MarkdownModeControlStyle",
      "case menu",
      "case segmented",
      "struct MarkdownToolbarMetrics",
      "static let pointer = MarkdownToolbarMetrics",
      "static let touch = MarkdownToolbarMetrics",
      "static let itemSpacing: CGFloat = 2",
      "static let groupDividerHeight: CGFloat = 16",
      "static let groupDividerPadding: CGFloat = 4",
      "static let groupDividerOpacity: Double = 0.28",
      "static let inactiveForegroundOpacity: Double = 0.86",
      "static let hoverBackgroundOpacity: Double = 0.065",
      "case .livePreview: \"实时预览\"",
      "case .source: \"源码\"",
      "isModeControlHovered ? Color.primary.opacity(0.06) : Color.clear",
      "characterCount: showsHeader || text.isEmpty ? nil : text.count",
      "private static let commandGroups",
      "[.bold, .italic, .strikethrough, .inlineCode]",
      "[.heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote]",
      "[.link]",
      "MarkdownToolbarMetrics.itemSpacing",
      "MarkdownToolbarMetrics.groupDividerHeight",
      "MarkdownToolbarMetrics.groupDividerPadding",
      "MarkdownToolbarMetrics.groupDividerOpacity",
      "Color.primary.opacity(MarkdownToolbarMetrics.hoverBackgroundOpacity)",
      "Color.primary.opacity(MarkdownToolbarMetrics.inactiveForegroundOpacity)",
      "markdown-source-mode-note",
      "源码模式 · 直接编辑 Markdown",
      "shouldShowSourcePlaceholder(for text: String, isFocused: Bool) -> Bool",
      "shouldShowLivePlaceholder(for text: String, isFocused: Bool) -> Bool",
      "text.isEmpty && !isFocused",
      "输入描述，说明背景、范围或验收标准…",
    ] {
      XCTAssertTrue(editor.contains(marker), "Missing Markdown editor refinement marker: \(marker)")
    }
    XCTAssertEqual(editor.components(separatedBy: ".primary.opacity(0.035)").count - 1, 0)
    XCTAssertFalse(editor.contains("#if os"), "Shared Markdown editor must select platform metrics without conditional OS compilation")
    XCTAssertFalse(editor.contains("\"Live Preview\""), "UI strings must not mix English Live Preview with Chinese 源码")

    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    XCTAssertTrue(taskEditor.contains("model.platformCapabilities.platform == .macOS ? .menu : .segmented"))
    XCTAssertTrue(taskEditor.contains("showsBackground: false"))
    XCTAssertTrue(taskEditor.contains("toolbarMetrics: model.platformCapabilities.platform == .macOS ? .pointer : .touch"))
    XCTAssertTrue(taskEditor.contains("paneHeight: 96"))
    XCTAssertTrue(taskEditor.contains("descriptionWorkspace(paneHeight: isCompactWidth ? 360 : 448)"))
    XCTAssertTrue(taskEditor.contains("private var markdownPaneHeight: CGFloat {\n        132\n    }"))
    XCTAssertTrue(taskEditor.contains("headerLeadingInset: 8"))
    XCTAssertFalse(taskEditor.contains("编辑基于任务版本"), "Task editor must not expose internal task version metadata")
    XCTAssertFalse(taskEditor.contains("draft.taskID != nil || validationMessage != nil"), "Status sections must only appear for actionable validation or conflict messages")
  }

  func testTaskEditorSheetUsesHIGGroupedFormAndNativeControls() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    for marker in [
      "Form {",
      ".formStyle(.grouped)",
      ".labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))",
      "private struct ClassicTaskFormRowStyle: LabeledContentStyle {\n    let labelWidth: CGFloat",
      ".frame(width: labelWidth, alignment: .leading)",
      "@ScaledMetric(relativeTo: .callout) private var macOSFormLabelWidth: CGFloat = 52",
      "@ScaledMetric(relativeTo: .callout) private var macOSShortFormLabelWidth: CGFloat = 32",
      "@ScaledMetric(relativeTo: .callout) private var iOSFormLabelWidth: CGFloat = 76",
      "@ScaledMetric(relativeTo: .callout) private var iOSShortFormLabelWidth: CGFloat = 40",
      "private var formPrimaryLabelWidth: CGFloat",
      "model.platformCapabilities.platform == .macOS ? macOSFormLabelWidth : iOSFormLabelWidth",
      "private var formShortLabelWidth: CGFloat",
      "model.platformCapabilities.platform == .macOS ? macOSShortFormLabelWidth : iOSShortFormLabelWidth",
      "HStack(alignment: .center, spacing: 8)",
      ".scrollContentBackground(.hidden)",
      "titleInput\n                    .font(.title2.weight(.semibold))\n                    .textFieldStyle(.plain)",
      "LabeledContent(\"优先级\")",
      "TaskPrioritySegmentedControl(",
      "selection: $draft.priority",
      "priorities: orderedPriorities",
      "usesExpandedTouchTarget: model.platformCapabilities.platform == .iOS || isCompactWidth",
      ".fixedSize()",
      "private struct TaskPrioritySegmentedControl: View",
      "@Binding var selection: TaskPriority",
      "let priorities: [TaskPriority]",
      "let usesExpandedTouchTarget: Bool",
      "TaskPrioritySegmentedControl(",
      "TaskFormSegmentedControl(",
      "TaskSegmentedOption(value: $0, label: $0.code, tint: $0.tint)",
      "segmentWidth: usesExpandedTouchTarget ? 36 : 40",
      "segmentHeight: usesExpandedTouchTarget ? 44 : 24",
      "private struct TaskStatusSegmentedControl: View",
      "@Binding var selection: TaskStatus",
      "let statuses: [TaskStatus]",
      "TaskStatusSegmentedControl(",
      "selection: $draft.status",
      "statuses: orderedStatuses",
      "TaskSegmentedOption(value: $0, label: $0.title, tint: $0.tint)",
      "segmentWidth: usesExpandedTouchTarget ? 50 : 56",
      "accessibilityIdentifier: \"task-status\"",
      "private struct TaskFormSegmentedControl<Value: Hashable>: View",
      ".foregroundStyle(option.tint)",
      ".fill(option.tint.opacity(colorScheme == .dark ? 0.24 : 0.14))",
      "option.tint.opacity(colorScheme == .dark ? 0.55 : 0.36)",
      ".accessibilityRepresentation {",
      "Picker(selection: $selection)",
      ".pickerStyle(.segmented)",
      ".accessibilityIdentifier(accessibilityIdentifier)",
      "LabeledContent(\"状态\")",
      "LabeledContent(\"负责人\")",
      "chevron.up.chevron.down",
      "LabeledContent(\"开始日期\")",
      "LabeledContent(\"截止日期\")",
      ".datePickerStyle(.compact)",
      "LabeledContent(\"工时\")",
      "TextField(\"工时\", value: durationDisplayBinding, format: .number)",
      "Stepper(\"调整工时\", value: durationDaysStepBinding, in: 1...365)",
      "Picker(\"工时单位\", selection: $durationUnit)",
      "task-duration-unit",
      "enum TaskDurationUnit: String, CaseIterable, Identifiable",
      "static let hoursPerDay = 8",
      "case .hours: \"小时\"",
      "case .days: \"天\"",
      "usesStackedFormRows",
      "isCompactWidth || dynamicTypeSize.isAccessibilitySize",
      "priorityStatusRow",
      "scheduleDurationRow",
      "classicInlineField(\"优先级\", labelWidth: formPrimaryLabelWidth)",
      "classicInlineField(\"状态\", labelWidth: formShortLabelWidth)",
      "classicInlineField(\"开始日期\", labelWidth: formPrimaryLabelWidth)",
      "classicInlineField(\"截止日期\", labelWidth: formPrimaryLabelWidth)",
      "classicInlineField(\"工时\", labelWidth: formShortLabelWidth)",
      ".lineLimit(1)\n                .multilineTextAlignment(.leading)\n                .frame(width: labelWidth, alignment: .leading)",
      "private var statusPicker: some View",
      "TaskStatusSegmentedControl(",
      ".padding(.vertical, isCompactWidth ? 13 : 3)",
      "            .menuStyle(.button)\n            .buttonStyle(.plain)\n            .menuIndicator(.hidden)\n            .frame(minHeight: isCompactWidth ? 44 : 24, alignment: .leading)\n            .accessibilityLabel(\"任务负责人\")",
      ".accessibilityIdentifier(\"task-editor-form\")",
      "buttonStyle(.borderedProminent)",
      ".background(.background)",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing HIG grouped form marker: \(marker)")
    }
    for forbidden in [
      "kshiftGlassCard",
      "GlassEffectContainer",
      "ultraThinMaterial",
      "RadialGradient",
      "sheetBackdrop",
      "priorityStrip",
      "statusStrip",
      "compactMetadataFields",
      "selectedPriorityForeground",
      "Picker(\"优先级\", selection: $draft.priority)",
      "Picker(\"状态\", selection: $draft.status)",
      ".pickerStyle(.menu)",
      "statusPickerLeadingCompensation",
      ".frame(width: 88, alignment: .trailing)",
      "labelWidth: 88",
      "labelWidth: 64",
      "labelWidth: 44",
      "labelWidth: 36",
    ] {
      XCTAssertFalse(taskEditor.contains(forbidden), "Task editor sheet must not retain legacy glass/card form marker: \(forbidden)")
    }
    XCTAssertEqual(
      taskEditor.components(separatedBy: "classicInlineField(\"开始日期\", labelWidth: formPrimaryLabelWidth)").count - 1,
      1,
      "Regular sheet and regular popover must share the single scheduleDurationRow start-date label column"
    )
    XCTAssertEqual(
      taskEditor.components(separatedBy: "classicInlineField(\"截止日期\", labelWidth: formPrimaryLabelWidth)").count - 1,
      1,
      "Regular sheet and regular popover must share the single scheduleDurationRow due-date label column"
    )
    XCTAssertEqual(
      taskEditor.components(separatedBy: ".labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))").count - 1,
      2,
      "All LabeledContent task-editor rows must share the primary label column"
    )
    XCTAssertTrue(taskEditor.contains("[.urgent, .high, .medium, .low]"), "Priority segments must keep the compact P0/P1/P2/P3 order")
    XCTAssertTrue(taskEditor.contains("[.todo, .inProgress, .blocked, .done]"), "Status segments must keep the linear status order")
    XCTAssertEqual(
      taskEditor.components(separatedBy: "TaskFormSegmentedControl(").count - 1,
      2,
      "Priority and status must share the same flat segmented control implementation"
    )
  }

  func testTaskPrioritySegmentsUseDistinctSemanticColorsAndNativeAccessibility() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let theme = try source("Sources/KshiftUI/Theme.swift")
    for marker in [
      "private struct TaskFormSegmentedControl<Value: Hashable>: View",
      "private struct TaskPrioritySegmentedControl: View",
      "@Binding var selection: TaskPriority",
      "let priorities: [TaskPriority]",
      "let usesExpandedTouchTarget: Bool",
      "TaskFormSegmentedControl(",
      "TaskSegmentedOption(value: $0, label: $0.code, tint: $0.tint)",
      "segmentWidth: usesExpandedTouchTarget ? 36 : 40",
      "segmentHeight: usesExpandedTouchTarget ? 44 : 24",
      ".foregroundStyle(option.tint)",
      ".fill(option.tint.opacity(colorScheme == .dark ? 0.24 : 0.14))",
      "option.tint.opacity(colorScheme == .dark ? 0.55 : 0.36)",
      ".accessibilityRepresentation {",
      "Picker(selection: $selection)",
      ".pickerStyle(.segmented)",
      "accessibilityIdentifier: \"task-priority\"",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing priority segment marker: \(marker)")
    }
    for marker in [
      "case .low: .secondary",
      "case .medium: .blue",
      "case .high: .orange",
      "case .urgent: .red",
    ] {
      XCTAssertTrue(theme.contains(marker), "TaskPriority tint mapping must keep a distinct semantic color: \(marker)")
    }
    XCTAssertFalse(taskEditor.contains("Picker(\"优先级\", selection: $draft.priority)"), "Priority selector must not use a single-accent native Picker")
  }

  func testTaskStatusSegmentsUseDistinctSemanticColorsAndNativeAccessibility() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let theme = try source("Sources/KshiftUI/Theme.swift")
    for marker in [
      "private struct TaskFormSegmentedControl<Value: Hashable>: View",
      "private struct TaskStatusSegmentedControl: View",
      "@Binding var selection: TaskStatus",
      "let statuses: [TaskStatus]",
      "let usesExpandedTouchTarget: Bool",
      "TaskFormSegmentedControl(",
      "TaskSegmentedOption(value: $0, label: $0.title, tint: $0.tint)",
      "segmentWidth: usesExpandedTouchTarget ? 50 : 56",
      "segmentHeight: usesExpandedTouchTarget ? 44 : 24",
      "selectionAnimationID: \"status-selection\"",
      "accessibilityTitle: \"状态\"",
      "accessibilityValue: selection.title",
      "accessibilityIdentifier: \"task-status\"",
      "Picker(selection: $selection)",
      ".pickerStyle(.segmented)",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing status segment marker: \(marker)")
    }
    for marker in [
      "case .todo: .secondary",
      "case .inProgress: .blue",
      "case .blocked: .orange",
      "case .done: .green",
    ] {
      XCTAssertTrue(theme.contains(marker), "TaskStatus tint mapping must keep a distinct semantic color: \(marker)")
    }
    XCTAssertFalse(taskEditor.contains("Picker(\"状态\", selection: $draft.status)"), "Status selector must not use a dropdown menu")
    XCTAssertFalse(taskEditor.contains("Picker(\"状态\", selection: $selection)"), "Status selector must use the shared flat segmented control")
  }

  func testTaskEditorPopoverSharesHIGGroupedFormAndNativeControls() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    for marker in [
      "private var popoverFormContent: some View",
      "taskEditorForm(",
      "paneHeight: 96",
      "private enum TaskEditorScheduleLayout {\n    case stacked\n    case inline\n}",
      "scheduleLayout: usesStackedFormRows ? .stacked : .inline",
      "showsValidationMessage: false",
      "private func taskEditorForm(",
      "scheduleLayout == .stacked",
      "priorityStatusRow",
      "scheduleDurationRow",
      "durationFormRow",
      "presentation == .anchoredPopover ? 320 : nil",
      "presentation == .anchoredPopover ? 420 : nil",
      "presentation: .anchoredPopover",
      "popoverFormContent\n\n            Divider()\n\n            popoverFooter",
      "width: isCompactWidth ? (presentation == .anchoredPopover ? 320 : nil) : 640",
      "height: isCompactWidth ? (presentation == .anchoredPopover ? 420 : nil) : 620",
      ".formStyle(.grouped)",
      ".labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))",
      ".accessibilityIdentifier(\"task-editor-popover\")",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing HIG popover form marker: \(marker)")
    }
    for forbidden in [
      "TaskPopoverInputSurface",
      "TaskMetadataControlLabel",
      "popoverPropertyFields",
      "popoverFieldGroup",
      "metadataFieldGroup",
      "fieldGroup(",
      "popoverMarkdownSection",
      "startDueDateRow",
      "ScrollView {\n                popoverFields",
    ] {
      XCTAssertFalse(taskEditor.contains(forbidden), "Task editor popover must not retain legacy card form marker: \(forbidden)")
    }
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
      "private var commandIcon: some View",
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
