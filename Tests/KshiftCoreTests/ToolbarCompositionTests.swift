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
      "private var usesMacOSPointerChrome: Bool",
      "model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular",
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
      "private var usesMacOSPointerChrome: Bool",
      "model.platformCapabilities.platform == .macOS",
      "schedulePresentationMenu",
      "schedulePeriodSegmentedControl",
      "scheduleDensityMenu",
      ".accessibilityElement(children: .ignore)",
      ".accessibilityLabel(title)",
      "identifier: \"schedule-display-group\"",
      "\"schedule-presentation\"",
      "\"schedule-period\"",
      "\"schedule-density\"",
      "model.schedulePresentation == presentation",
      "model.setSchedulePeriod($0)",
      "model.scheduleDensity == density",
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing People Schedule single-layer menu marker: \(marker)")
    }
    XCTAssertTrue(schedule.contains("surface: .plain"), "The iOS branch must keep native segmented controls as a plain group")
    XCTAssertTrue(schedule.contains(".pickerStyle(.segmented)"))
  }

  func testPeopleScheduleCalendarModesShareProjectionAndInteractionContract() throws {
    let calendarView = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleCalendarView.swift")
    for marker in [
      "struct PeopleScheduleCalendarContentView",
      "PeopleScheduleYearView",
      "PeopleScheduleMonthView",
      "PeopleScheduleDayColumnsView",
      "PeopleScheduleAgendaView",
      "PeopleScheduleMultiWeekView",
      #"schedule-\(presentation.rawValue)-view"#,
      "TapGesture(count: 2)",
      "model.openScheduleDay(day.date)",
      "model.openScheduleMonth(monthStart)",
      ".taskEditorPopover(",
      "model.moveTask(",
      "model.moveScheduleTask(",
      ".dropDestination(for: String.self)",
      ".kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)",
      "ScheduleCalendarMetrics.visibleTaskLimit",
      "ScheduleTaskHoverPreviewModifier",
      "RuntimeTaskOrdering.sorted(",
      "accessibilityIdentifier",
    ] {
      XCTAssertTrue(calendarView.contains(marker), "Missing People Schedule calendar marker: \(marker)")
    }

    let layout = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleCalendarLayout.swift")
    for marker in [
      "struct PeopleScheduleCalendarDay",
      "struct PeopleScheduleAgendaSection",
      "monthGridDays(",
      "monthStarts(",
      "multiWeekDays(",
      "tasksByDay(",
      "agendaSections(",
    ] {
      XCTAssertTrue(layout.contains(marker), "Missing People Schedule calendar layout marker: \(marker)")
    }

    let model = try source("Sources/KshiftUI/AppModel.swift")
    for marker in [
      "case year",
      "case multiDay",
      "case multiWeek",
      "func setSchedulePresentation",
      "func openScheduleDay",
      "func openScheduleMonth",
      "var isCalendarStyle",
      "var scheduleVisibleTaskCount",
    ] {
      XCTAssertTrue(model.contains(marker), "Missing People Schedule calendar model marker: \(marker)")
    }

    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    for marker in [
      "presentationMenuContent",
      "compactSchedulePresentationMenu",
      "plainSchedulePresentationMenu",
      "model.schedulePresentation.usesSchedulePeriod",
      "PeopleScheduleCalendarContentView(model: model)",
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing People Schedule calendar toolbar marker: \(marker)")
    }
  }

  func testScheduleMatrixUsesDensityMetricsAndOverflowAccess() throws {
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    let matrixStart = try XCTUnwrap(schedule.range(of: "private var scheduleLoadMatrix: some View {"))
    let matrixEnd = try XCTUnwrap(
      schedule.range(of: "private func matrixColumnWidth(", range: matrixStart.upperBound..<schedule.endIndex)
    )
    let matrixSource = String(schedule[matrixStart.lowerBound..<matrixEnd.lowerBound])
    XCTAssertTrue(matrixSource.contains(".defaultScrollAnchor(.topLeading)"))
    XCTAssertTrue(matrixSource.contains(".scrollBounceBehavior(.basedOnSize)"))
    for marker in [
      "ScheduleTaskMetrics.matrixRowHeight(",
      "ScheduleTaskMetrics.matrixTaskPartition(",
      "ScheduleTaskMetrics.matrixTaskRowHeight(",
      ".defaultScrollAnchor(.topLeading)",
      ".scrollBounceBehavior(.basedOnSize)",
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
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let timeMenuStart = try XCTUnwrap(taskEditor.range(of: "private func eventTimeMenu("))
    let timeMenuEnd = try XCTUnwrap(
      taskEditor.range(of: "private func applyTimedEventDuration(", range: timeMenuStart.upperBound..<taskEditor.endIndex)
    )
    let timeMenuSource = String(taskEditor[timeMenuStart.lowerBound..<timeMenuEnd.lowerBound])
    XCTAssertTrue(timeMenuSource.contains("title: target"))
    XCTAssertFalse(
      timeMenuSource.contains("compactDurationLabel(minutes: duration)"),
      "End-time menu rows must not repeat compact duration text"
    )
  }

  func testPeopleScheduleStatusControlUsesSharedSemanticGlyphAndNativeMenu() throws {
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    for marker in [
      "private struct ScheduleTaskStatusMenu: View",
      "private struct ScheduleTaskStatusGlyph: View",
      "private var statusGlyph: some View",
      "ScheduleTaskStatusGlyph(",
      "isHovering: $isStatusHovering",
      "focus: $isStatusFocused",
      "Image(systemName: status.symbol)",
      ".symbolRenderingMode(.monochrome)",
      ".foregroundStyle(status.tint)",
      "ScheduleTaskMetrics.statusGlyphSize(",
      "Toggle(",
      "get: { task.status == status }",
      "set: { isSelected in",
      "guard isSelected, task.status != status else { return }",
      "Label(status.title, systemImage: status.symbol)",
      ".menuStyle(.button)",
      ".buttonStyle(.plain)",
      ".menuIndicator(.hidden)",
      "isHovering || isFocused",
      "Color.primary.opacity(feedbackOpacity)",
      #".accessibilityLabel("\(task.title)，\(task.priority.code)，状态 \(task.status.title)。更改状态")"#,
      #"accessibilityIdentifier("schedule-status-\(task.id)")"#,
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing schedule status control marker: \(marker)")
    }
    for forbidden in [
      "ScheduleTaskStatusBadge",
      "ScheduleTaskStatusButton",
      "Circle().fill(accent)",
      "Color.white.opacity(0.96)",
      "circle.dashed",
      "clock.fill",
      "exclamationmark.octagon.fill",
      "#8E8E93",
      "#0A84FF",
      "#FF453A",
      "#30D158",
      "#0057C8",
      "#A61B1B",
      "#0F7A3D",
    ] {
      XCTAssertFalse(
        schedule.contains(forbidden),
        "People Schedule must not restore the legacy status badge marker: \(forbidden)"
      )
    }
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
      "@State private var lastKnownSource: String",
      ".onKeyPress(phases: .down)",
      "private func handleKeyPress",
      "press.modifiers.contains(.command)",
      "MarkdownEditHistory",
      "undoLastEdit",
      "redoLastEdit",
      "Button(\"撤销 Markdown 编辑\")",
      "Button(\"重做 Markdown 编辑\")",
      ".keyboardShortcut(\"z\", modifiers: .command)",
      ".keyboardShortcut(\"z\", modifiers: [.command, .shift])",
      "MarkdownLivePreviewStyler.applyPresentation",
      "MarkdownLivePreviewEditing.handleInsertedNewline",
      "MarkdownLivePreviewEditing.handleDeletedCharacter",
      "await Task.yield()",
    ] {
      XCTAssertTrue(editor.contains(marker), "Missing Markdown editor refinement marker: \(marker)")
    }
    XCTAssertFalse(
      editor.contains("Task.sleep(for: .milliseconds(250))"),
      "Live Preview must refresh within one render frame without the legacy 250ms debounce"
    )
    XCTAssertEqual(editor.components(separatedBy: ".primary.opacity(0.035)").count - 1, 0)
    XCTAssertFalse(editor.contains("#if os"), "Shared Markdown editor must select platform metrics without conditional OS compilation")
    XCTAssertFalse(editor.contains("\"Live Preview\""), "UI strings must not mix English Live Preview with Chinese 源码")

    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    XCTAssertTrue(taskEditor.contains("usesMacOSPointerLayout ? .menu : .segmented"))
    XCTAssertTrue(taskEditor.contains("showsBackground: false"))
    XCTAssertTrue(taskEditor.contains("toolbarMetrics: usesMacOSPointerLayout ? .pointer : .touch"))
    XCTAssertTrue(taskEditor.contains("paneHeight: layoutMode == .compact ? (isCompactWidth ? 64 : 120) : (isCompactWidth ? 220 : 280)"))
    XCTAssertTrue(taskEditor.contains("paneHeight: layoutMode == .compact ? (isCompactWidth ? 96 : 144) : (isCompactWidth ? 360 : 448)"))
    XCTAssertTrue(taskEditor.contains("showsHeader: layoutMode == .detail"))
    XCTAssertTrue(taskEditor.contains("showsToolbar: true"))
    XCTAssertFalse(taskEditor.contains("detailSheetContent"))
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
      "@ScaledMetric(relativeTo: .callout) private var iOSFormLabelWidth: CGFloat = 76",
      "private var formPrimaryLabelWidth: CGFloat",
      "usesMacOSPointerLayout ? macOSFormLabelWidth : iOSFormLabelWidth",
      "private var usesMacOSPointerLayout: Bool",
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
      "LabeledContent(\"全天\")",
      "LabeledContent(\"开始\")",
      "LabeledContent(\"结束\")",
      ".datePickerStyle(.graphical)",
      "DatePicker(title, selection: $selection, displayedComponents: .date)",
      "TaskEventDateButton(",
      "private func eventTimeMenu(",
      "TaskEventSchedulePolicy.startTimeOptions",
      "TaskEventSchedulePolicy.startTimeOptions(includingMinute: currentStartMinute)",
      "TaskEventSchedulePolicy.endDurationOptions",
      "TaskEventSchedulePolicy.endDurationOptions(includingMinutes: currentDuration)",
      "PlannerCalendarTimeLayout.clockLabel",
      "title: target",
      "accessibilityValue = \"\\(displayValue)，\\(PlannerCalendarTimeLayout.durationLabel(minutes: currentDuration))\"",
      "accessibilityIdentifier(\"\\(identifier)-calendar\")",
      "private var allDayFormRow: some View",
      "private var eventStartFormRow: some View",
      "private var eventEndFormRow: some View",
      "Toggle(\"全天\", isOn: allDayBinding)",
      ".toggleStyle(.checkbox)",
      "task-all-day",
      "task-event-start",
      "task-event-end",
      "task-event-start-time",
      "task-event-end-time",
      "TaskEventSchedulePolicy.startDateTime",
      "TaskEventSchedulePolicy.endDateTime",
      "TaskEventSchedulePolicy.defaultTimedBlock",
      "private var eventDateTimeLayout: AnyLayout",
      "AnyLayout(VStackLayout(alignment: .leading, spacing: 6))",
      "PlannerCalendarTimeLayout.compactDurationLabel",
      "task-event-duration",
      "draft.timeBlock",
      "draft.plannedDate",
      "rememberedTimeBlock",
      "private var priorityFormRow: some View",
      "private var statusFormRow: some View",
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
      "priorityStatusRow",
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
      "LabeledContent(\"工时\")",
      "TextField(\"工时\"",
      "Stepper(\"调整工时\"",
      "Picker(\"工时单位\"",
      "task-duration-unit",
      "enum TaskDurationUnit",
      "scheduleDurationRow",
      "let length = PlannerCalendarTimeLayout.durationLabel(minutes: duration)",
      "private var durationFormRow: some View",
      "private var timeBlockFormRow: some View",
      "private var dateSegmentRow: some View",
      "private var hourSegmentRow: some View",
      "task-date-segment",
      "task-hour-segment",
      "task-time-block-mode",
      "task-time-block-duration",
      "task-time-block-range",
      "Text(\"不指定\")",
      "Text(\"全天\").tag(false)",
      "classicInlineField(\"开始日期\"",
      "classicInlineField(\"截止日期\"",
      "classicInlineField(\"工时\"",
    ] {
      XCTAssertFalse(taskEditor.contains(forbidden), "Task editor sheet must not retain legacy glass/card form marker: \(forbidden)")
    }
    XCTAssertEqual(
      taskEditor.components(separatedBy: "LabeledContent(\"全天\")").count - 1,
      1,
      "Task editor must expose exactly one all-day row"
    )
    XCTAssertEqual(
      taskEditor.components(separatedBy: "LabeledContent(\"开始\")").count - 1,
      1,
      "Task editor must expose exactly one start row"
    )
    XCTAssertEqual(
      taskEditor.components(separatedBy: "LabeledContent(\"结束\")").count - 1,
      1,
      "Task editor must expose exactly one end row"
    )
    XCTAssertGreaterThanOrEqual(
      taskEditor.components(separatedBy: "Toggle(\"全天\", isOn: allDayBinding)").count - 1,
      1,
      "Task editor must expose a native all-day checkbox/toggle on each platform branch"
    )
    XCTAssertFalse(taskEditor.contains("durationUnit"), "Event schedule must not reintroduce a competing work-hours unit")
    XCTAssertEqual(
      taskEditor.components(separatedBy: ".labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))").count - 1,
      1,
      "The shared task-editor form must apply one primary label column to all rows"
    )
    XCTAssertTrue(taskEditor.contains("[.urgent, .high, .medium, .low]"), "Priority segments must keep the compact P0/P1/P2/P3 order")
    XCTAssertTrue(taskEditor.contains("[.todo, .inProgress, .blocked, .done]"), "Status segments must keep the linear status order")
    XCTAssertEqual(
      taskEditor.components(separatedBy: "TaskFormSegmentedControl(").count - 1,
      2,
      "Priority and status must share the same flat segmented control implementation"
    )
  }

  func testPeopleScheduleTaskBarDoesNotDisplayPriorityTag() throws {
    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    let capsule = schedule.components(
      separatedBy: "private struct PeopleScheduleTaskCapsule: View {"
    ).last ?? ""
    XCTAssertFalse(capsule.contains("showsPriorityBadge"))
    XCTAssertFalse(capsule.contains("Text(task.priority.code)"))
    XCTAssertTrue(capsule.contains("Text(\"\\(slice.dayCount) 天\")"))
    XCTAssertTrue(capsule.contains("task.priority.code"), "VoiceOver must still announce priority")
    XCTAssertTrue(capsule.contains("palette.fill.opacity"), "Priority tint remains the task-bar surface color")
  }

  func testTaskEditorModesUseNativeControlAndPreserveDraft() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    for marker in [
      "enum TaskEditorLayoutMode: String, CaseIterable, Identifiable",
      "case .compact: \"简约\"",
      "case .detail: \"详情\"",
      "private var layoutModeBinding: Binding<TaskEditorLayoutMode>",
      "private func editorLayoutControl(width: CGFloat) -> some View",
      ".pickerStyle(.segmented)",
      ".accessibilityIdentifier(\"task-editor-layout-mode\")",
      "editorLayoutControl(width: 132)",
      "editorLayoutControl(width: isCompactWidth ? 112 : 132)",
      "paneHeight: layoutMode == .compact ? (isCompactWidth ? 96 : 144) : (isCompactWidth ? 360 : 448)",
      "paneHeight: layoutMode == .compact ? (isCompactWidth ? 64 : 120) : (isCompactWidth ? 220 : 280)",
      "showsHeader: layoutMode == .detail",
      "showsToolbar: true",
      "layoutMode == .detail ? 900 : 680",
      "layoutMode == .detail ? 760 : 720",
      "layoutMode == .detail ? 720 : 420",
      "layoutMode == .detail ? 720 : 680",
      "private var usesInlineScheduleRow: Bool",
      "!isCompactWidth && !dynamicTypeSize.isAccessibilitySize",
      "private var inlineScheduleRow: some View",
      "task-detail-schedule-row",
      "scheduleDurationMarker",
      "PlannerCalendarTimeLayout.compactDurationLabel",
      "task-event-duration",
      "private var allDayControl: some View",
      "private var eventStartControl: some View",
      "private var eventEndControl: some View",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing task editor layout mode marker: \(marker)")
    }
    guard let rowStart = taskEditor.range(of: "private var inlineScheduleRow: some View")?.lowerBound,
          let rowEnd = taskEditor.range(of: "@ViewBuilder\n    private var scheduleDurationMarker")?.lowerBound
    else {
      XCTFail("Missing inline schedule row boundary")
      return
    }
    let inlineRow = String(taskEditor[rowStart..<rowEnd])
    XCTAssertFalse(inlineRow.contains("Text(\"开始\")"), "Inline schedule row must not repeat a visible Start label")
    XCTAssertFalse(inlineRow.contains("Text(\"结束\")"), "Inline schedule row must not repeat a visible End label")
    XCTAssertTrue(inlineRow.contains("scheduleDurationMarker"))
    guard let markerStart = taskEditor.range(of: "private var scheduleDurationMarker")?.lowerBound,
          let markerEnd = taskEditor.range(of: "private var eventDateTimeLayout")?.lowerBound
    else {
      XCTFail("Missing schedule duration marker boundary")
      return
    }
    let durationMarker = String(taskEditor[markerStart..<markerEnd])
    XCTAssertTrue(durationMarker.contains("arrow.right"))
    XCTAssertTrue(durationMarker.contains("task-event-duration"))
    XCTAssertFalse(taskEditor.contains("detailSheetContent"), "Detail mode must keep the full metadata form, not a description-only sheet")
    XCTAssertFalse(taskEditor.contains("markdownPaneHeight"), "Layout modes must own their Markdown pane height")
  }

  func testTaskEditorReminderMenuAndLocalNotificationPolicyUseNativeControls() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let reminder = try source("Sources/KshiftUI/TaskReminderScheduler.swift")
    let formStart = try XCTUnwrap(taskEditor.range(of: "reminderFormRow")?.lowerBound)
    let tagsStart = try XCTUnwrap(taskEditor.range(of: "tagFormRow")?.lowerBound)
    XCTAssertLessThan(formStart, tagsStart, "Reminder row must appear before the tag row")

    for marker in [
      "private var reminderFormRow: some View",
      "private func reminderMenu(compactSummary: Bool, showsChevron: Bool) -> some View",
      "ForEach(TaskReminderPolicy.options)",
      "systemName: \"bell\"",
      "activeSystemName: \"bell.fill\"",
      "Color.accentColor : Color.secondary",
      "TaskReminderPolicy.title(for: draft.reminderMinutesBefore)",
      "TaskReminderPolicy.compactTitle(for: draft.reminderMinutesBefore)",
      "customCalendarOption = .reminder",
      "Label(\"自定义…\"",
      "accessibilityIdentifier(\"task-reminder\")",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing task reminder UI marker: \(marker)")
    }

    for marker in [
      "static let options: [TaskReminderOption]",
      "提前 5 分钟",
      "提前 15 分钟",
      "提前 30 分钟",
      "提前 1 小时",
      "提前 2 小时",
      "提前 1 天",
      "static func fireDate(for task: TaskItem",
      "static func fireDate(for draft: TaskDraft",
      "UNCalendarNotificationTrigger",
      "requestAuthorization",
      "pendingNotificationRequests",
      "reminderIdentifierPrefix + task.id",
      "travelIdentifierPrefix + task.id",
      "TaskTravelPolicy.fireDate(for: task",
      "TaskTravelPolicy.notificationBody",
      "static func compactTitle(for minutes: Int?)",
    ] {
      XCTAssertTrue(reminder.contains(marker), "Missing task reminder policy marker: \(marker)")
    }
  }

  func testTaskTagPickerUsesNativeMenuStyleAndCheckmarkPopover() throws {
    let tags = try source("Sources/KshiftUI/TaskTagsView.swift")
    guard let pickerStart = tags.range(of: "struct TaskTagPicker: View {")?.lowerBound,
          let popoverStart = tags.range(of: "private struct TaskTagPickerPopover: View {")?.lowerBound,
          pickerStart < popoverStart
    else {
      return XCTFail("Expected TaskTagPicker and TaskTagPickerPopover")
    }
    let picker = String(tags[pickerStart..<popoverStart])
    for marker in [
      "Circle()",
      "chevron.up.chevron.down",
      ".buttonStyle(.plain)",
      ".accessibilityIdentifier(\"task-tags-picker\")",
      ".accessibilityValue(fullSummary)",
      ".help(fullSummary)",
      "TaskTagPickerPopover(",
      "allTags: allTags",
      "TaskTagSummary(tags: tags)",
      "private struct TaskTagSummary: View",
      "ViewThatFits(in: .horizontal)",
      "(0...tags.count).reversed()",
      "tags.prefix(visibleCount)",
      #"+\(tags.count - visibleCount)"#,
      ".fixedSize(horizontal: true, vertical: false)",
    ] {
      XCTAssertTrue(picker.contains(marker), "Native tag row missing marker: \(marker)")
    }
    XCTAssertFalse(picker.contains("Capsule()"), "Tag row must not use custom capsule chips")
    XCTAssertFalse(
      picker.contains(##"return "#\(first) +\(tags.count - 1)""##),
      "Tag summary must not collapse to the first tag + count when more tags fit"
    )
    XCTAssertFalse(
      picker.contains(".truncationMode(.tail)"),
      "Individual tags must stay complete; only the overflow count may replace remaining tags"
    )
    XCTAssertFalse(tags.contains(".accessibilityIdentifier(\"task-tags-popover\")"), "Container IDs must not override child identifiers")
    for marker in [
      "TextField(\"新建标签\", text: $input)",
      "checkmark.circle.fill",
      ".accessibilityIdentifier(\"task-tags-done\")",
      ".accessibilityIdentifier(\"task-tag-option-\\(tag)\")",
      "Button(\"完成\", action: onDone)",
    ] {
      XCTAssertTrue(tags.contains(marker), "Tag picker popover missing marker: \(marker)")
    }
    XCTAssertTrue(
      try source("Sources/KshiftUI/TaskEditorView.swift").contains("TaskTagPicker(tags: $draft.tags, availableTags: model.availableTags)"),
      "Task editor must render the native tag picker row"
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
      "paneHeight: layoutMode == .compact ? (isCompactWidth ? 64 : 120) : (isCompactWidth ? 220 : 280)",
      "showsValidationMessage: false",
      "private func taskEditorForm(",
      "priorityFormRow",
      "statusFormRow",
      "allDayFormRow",
      "eventStartFormRow",
      "eventEndFormRow",
      "task-all-day",
      "task-event-start",
      "task-event-end",
      "presentation == .anchoredPopover ? 320 : nil",
      "presentation: .anchoredPopover",
      "editorLayoutControl(width: isCompactWidth ? 112 : 132)",
      "layoutModeBinding",
      "layoutMode == .detail ? 720 : 420",
      "layoutMode == .detail ? 720 : 680",
      "inlineScheduleRow",
      "tagFormRow",
      "TaskTagPicker(tags: $draft.tags, availableTags: model.availableTags)",
      "popoverFormContent\n                .disabled(isReadOnly)\n\n            Divider()\n\n            popoverFooter",
      "width: isCompactWidth ? (presentation == .anchoredPopover ? 320 : nil) : (layoutMode == .detail ? 720 : 420)",
      "height: isCompactWidth ? (presentation == .anchoredPopover ? 520 : nil) : (layoutMode == .detail ? 720 : 680)",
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
      "TaskTagEditor(tags: $draft.tags",
      "Section(\"标签\")",
      "TaskTagChip",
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

  func testObsidianStyleMarkdownCheckboxesAndListEditingAreWired() throws {
    let livePreview = try source("Sources/KshiftUI/Markdown/MarkdownLivePreview.swift")
    let editing = try source("Sources/KshiftUI/Markdown/MarkdownLivePreviewEditing.swift")
    for marker in [
      "checkboxBracketIndex",
      "styleRenderedCheckbox",
      "☐",
      "☑",
      "private static func isCheckbox",
    ] {
      XCTAssertTrue(livePreview.contains(marker), "Missing rendered checkbox marker: \(marker)")
    }
    for marker in [
      "struct MarkdownListContext",
      "case todo(marker: Character, checked: Bool)",
      "case orderedTodo(number: Int, checked: Bool)",
      "static func handleReturn",
      "static func handleInsertedNewline",
      "static func handleDeleteBackward",
      "static func handleDeletedCharacter",
      "isInsideFencedCode",
      "struct MarkdownEditHistory",
      "mutating func undo",
      "mutating func redo",
    ] {
      XCTAssertTrue(editing.contains(marker), "Missing Obsidian list editing marker: \(marker)")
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

  func testMacFullHeightSidebarUsesSingleWorkspaceSwitcherAndTitlebarTabsWithoutProjectSwitcher() throws {
    let sidebar = try source("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
    XCTAssertTrue(sidebar.contains("WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)"))
    XCTAssertFalse(sidebar.contains("ProjectSwitcherButton"))
    XCTAssertFalse(sidebar.contains("ProjectSwitcherStyle"))

    let shell = try source("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
    XCTAssertFalse(shell.contains("MacWorkspaceProjectSwitcher"))
    XCTAssertFalse(shell.contains("ProjectSwitcherButton("))
    XCTAssertFalse(shell.contains("style: .titlebar"))
    XCTAssertTrue(shell.contains("ProjectTabBar(workspace: workspace, presentation: .windowTitle)"))

    let tabBar = try source("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
    XCTAssertTrue(tabBar.contains(".accessibilityIdentifier(\"project-tabs\")"))
    XCTAssertTrue(tabBar.contains(".accessibilityIdentifier(\"new-project-tab\")"))

    let sidebarView = try source("Sources/KshiftUI/SidebarView.swift")
    XCTAssertTrue(sidebarView.contains("WorkspaceSwitcherButton(workspace: workspace, style: .sidebar)"))
    XCTAssertFalse(sidebarView.contains("ProjectSwitcherButton"))
    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    XCTAssertTrue(planner.contains("ProjectSwitcherButton("), "Compact iPhone project title keeps its project picker")
  }

  func testCapsulePressedStateAndToolbarFilterConvergence() throws {
    let glass = try source("Sources/KshiftUI/Styles/KshiftGlassStyle.swift")
    let groupedStart = try XCTUnwrap(glass.range(of: "private func groupedBody(configuration: Configuration) -> some View")?.lowerBound)
    let groupedEnd = try XCTUnwrap(glass.range(of: "private var shape: RoundedRectangle", range: groupedStart..<glass.endIndex)?.lowerBound)
    let grouped = String(glass[groupedStart..<groupedEnd])
    XCTAssertTrue(grouped.contains("Capsule(style: .continuous)"))
    XCTAssertTrue(grouped.contains(".padding(5)"))
    XCTAssertFalse(grouped.contains("RoundedRectangle(cornerRadius: 10"))

    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    XCTAssertTrue(schedule.contains("PlannerUtilityControls(model: model)"))
    XCTAssertTrue(schedule.contains("schedulePeriodSegmentedControl"))
    XCTAssertTrue(schedule.contains("KshiftProjectDatePickerButton("))

    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let primaryStart = try XCTUnwrap(root.range(of: "private var macWorkspacePrimaryGroup")?.lowerBound)
    let primaryEnd = try XCTUnwrap(root.range(of: "private var macWorkspaceOverflowMenu", range: primaryStart..<root.endIndex)?.lowerBound)
    let primary = String(root[primaryStart..<primaryEnd])
    XCTAssertTrue(primary.contains("macWorkspaceOverflowMenu"))
    let navigationStart = try XCTUnwrap(root.range(of: "private var macWorkspaceNavigation")?.lowerBound)
    let navigationEnd = try XCTUnwrap(root.range(of: "private var macWorkspaceFilterButton", range: navigationStart..<root.endIndex)?.lowerBound)
    let navigation = String(root[navigationStart..<navigationEnd])
    XCTAssertTrue(navigation.contains("macWorkspaceFilterButton"))
    XCTAssertEqual(root.components(separatedBy: "mac-workspace-filter-button").count - 1, 1)
    XCTAssertFalse(primary.contains("mac-workspace-filter-button"))
    XCTAssertTrue(root.contains("KshiftProjectDatePickerButton("))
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

  func testReadOnlyPeopleScheduleEmbedsSearchWithoutEmptyWindowToolbarRow() throws {
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    for marker in [
      "private var showsMacWorkspaceToolbar: Bool",
      "model.viewMode == .peopleSchedule && model.isReadOnlyAggregate",
      "if usesFullHeightMacShell, showsMacWorkspaceToolbar {",
    ] {
      XCTAssertTrue(root.contains(marker), "Missing read-only toolbar suppression marker: \(marker)")
    }

    let schedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
    for marker in [
      "private var embedsWorkspaceSearch: Bool",
      "model.isReadOnlyAggregate",
      "ViewThatFits(in: .horizontal)",
      "twoRowEmbeddedSearchScheduleToolbar",
      "accessibilityEmbeddedSearchScheduleToolbar",
      "scheduleWorkspaceSearch",
      "WorkspaceSearchField(text: $model.searchText)",
      "mac-workspace-search-group",
      "scheduleOverflowMenu",
      "mac-workspace-overflow",
      "if embedsWorkspaceSearch {\n                scheduleWorkspaceSearch\n                scheduleOverflowMenu\n            }",
      "scheduleNavigationGroup\n                Spacer(minLength: 8)\n                scheduleWorkspaceSearch\n                scheduleOverflowMenu",
      "scheduleDisplayGroup\n                Spacer(minLength: 8)\n                scheduleUtilityGroup",
    ] {
      XCTAssertTrue(schedule.contains(marker), "Missing embedded PeopleSchedule toolbar marker: \(marker)")
    }
    XCTAssertFalse(
      schedule.contains("scheduleCountLabel"),
      "PeopleSchedule toolbar must not render a task/person count summary"
    )
    XCTAssertEqual(
      schedule.components(separatedBy: #"accessibilityIdentifier("mac-workspace-search-group")"#).count - 1,
      1,
      "Embedded schedule search must have exactly one identifier"
    )
    XCTAssertEqual(
      schedule.components(separatedBy: #"accessibilityIdentifier("mac-workspace-overflow")"#).count - 1,
      1,
      "Read-only schedule overflow must have exactly one identifier"
    )
  }

  func testNavigationScenesComposeSemanticGroupsInStableOrder() throws {
    let expectations: [(String, [String])] = [
      (
        "Sources/KshiftUI/KshiftRootView.swift",
        [
          #"role: .navigation"#,
          #"role: .primary"#,
          #"ToolbarSpacer(.fixed)"#,
          #"mac-workspace-navigation-group"#,
          #"mac-workspace-primary-group"#,
          #"mac-workspace-overflow"#,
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

  func testBoardCardsAndDarkChromeUseFlatNativeHIGStructure() throws {
    let board = try source("Sources/KshiftUI/BoardView.swift")
    for marker in [
      "for visibleCount in stride(from: statusOrder.count, through: 1, by: -1)",
      "candidate >= minimumColumnWidth",
      "columnHorizontalPadding: CGFloat = 20",
      "columnSpacing: CGFloat = 10",
      "contentMargins(.horizontal, PlannerBoardLayout.columnHorizontalPadding, for: .scrollContent)",
      "PlannerBoardLayout.columnSpacing",
      "Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02)",
      "RoundedRectangle(cornerRadius: 5, style: .continuous)",
      ".fixedSize(horizontal: true, vertical: false)",
      ".scrollTargetBehavior(.viewAligned)",
    ] {
      XCTAssertTrue(board.contains(marker), "BoardView is missing readable-column marker: \(marker)")
    }
    XCTAssertFalse(board.contains("strokeBorder(.separator.opacity(0.45)"))

    let tabBar = try source("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
    for marker in [
      "if presentation == .windowTitle",
      "Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07)",
      "isHoveringNewTab ? Color.primary.opacity(0.08) : Color.clear",
      ".buttonStyle(.plain)",
      "新建项目 Tab",
    ] {
      XCTAssertTrue(tabBar.contains(marker), "ProjectTabBar is missing flat title-tab marker: \(marker)")
    }

    let snapshot = try source("Sources/KshiftUI/Workspace/MacSnapshotStatusControl.swift")
    XCTAssertTrue(snapshot.contains(".buttonStyle(.plain)"))
    XCTAssertTrue(snapshot.contains(".foregroundStyle(.secondary)"))
    XCTAssertFalse(snapshot.contains("KshiftCompactGlassButtonStyle"))

    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    XCTAssertTrue(planner.contains("BoardView(model: model)"))
    XCTAssertFalse(planner.contains("BoardView(model: model, scrollsWithinColumns: false)"))

    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let toolbarStart = try XCTUnwrap(root.range(of: "private var macWorkspaceToolbar")?.lowerBound)
    let toolbarEnd = try XCTUnwrap(root.range(of: "private var usesCompactProjectAudit")?.lowerBound)
    let toolbar = String(root[toolbarStart..<toolbarEnd])
    for marker in [
      "ViewThatFits(in: .horizontal)",
      "macWorkspaceToolbarSingleRow",
      "macWorkspaceToolbarTwoRow",
      "surface: .plain",
      ".background(.bar)",
      "WorkspaceSearchField(text: $model.searchText)",
      "mac-workspace-search-group",
      "刷新共享快照",
      "mac-workspace-overflow",
      "mac-workspace-refresh-button",
      "macWorkspaceFilterButton",
      "mac-workspace-filter-button",
      "Label(\"新建任务\", systemImage: \"plus\")",
      ".buttonStyle(.borderedProminent)",
      "Label(\"今天\", systemImage: \"calendar\")",
      ".frame(width: 32, height: 32)",
    ] {
      XCTAssertTrue(toolbar.contains(marker), "macOS workspace toolbar is missing HIG marker: \(marker)")
    }
    XCTAssertFalse(toolbar.contains("KshiftToolbarGlassRow"))
    XCTAssertFalse(toolbar.contains("KshiftCompactGlassButtonStyle()"))

    let searchStart = try XCTUnwrap(root.range(of: "struct WorkspaceSearchField")?.lowerBound)
    let search = String(root[searchStart..<root.endIndex])
    XCTAssertTrue(search.contains("RoundedRectangle(cornerRadius: 7, style: .continuous)"))
    XCTAssertTrue(search.contains("isFocused"))
    XCTAssertTrue(search.contains("workspace-search-field"))
    XCTAssertFalse(search.contains("Capsule(style: .continuous)"))
  }

  func testToolbarDoesNotReintroducePerButtonContainersOrMultipleProminentActions() throws {
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    XCTAssertEqual(root.components(separatedBy: "ToolbarItemGroup(placement: .primaryAction)").count - 1, 2)
    XCTAssertEqual(root.components(separatedBy: "ToolbarSpacer(.fixed)").count - 1, 2)

    let workList = try source("Sources/KshiftUI/WorkList/WorkListView.swift")
    XCTAssertFalse(workList.contains("toolbarActions"))
    XCTAssertEqual(workList.components(separatedBy: "role: .primary").count - 1, 1)
  }

  func testCalendarEntryUsesSingleToolbarAndFivePresentations() throws {
    let presentation = try source("Sources/KshiftUI/CalendarPresentation.swift")
    for marker in [
      "public enum CalendarPresentation",
      "case day",
      "case threeDay = \"three_day\"",
      "case week",
      "case month",
      "case list",
      "public enum PlannerCalendarProjection",
      "static let listDayCount = 14",
      "static func days(",
      "static func shift(",
      "static func rangeTitle(",
      "static func listSections(",
      "PlannerCalendarLayout.shiftMonth",
    ] {
      XCTAssertTrue(presentation.contains(marker), "Missing calendar presentation marker: \(marker)")
    }

    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    for marker in [
      "struct CalendarView: View",
      "case .day:",
      "PlannerCalendarDayWorkspace(model: model)",
      "case .threeDay, .week:",
      "PlannerCalendarTimelineView",
      "PlannerCalendarMonthView",
      "PlannerCalendarListView",
      #"calendar-month-task-\(dayKey)-\(task.id)"#,
      #"calendar-list-task-\(dayKey)-\(task.id)"#,
      "calendar-empty-new-task",
      "model.presentDetails(task)",
      "model.moveCalendarTask(",
      ".dropDestination(for: String.self)",
      ".kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)",
    ] {
      XCTAssertTrue(calendar.contains(marker), "Missing calendar view marker: \(marker)")
    }

    let planner = try source("Sources/KshiftUI/PlannerView.swift")
    for marker in [
      "private var calendarControls",
      "ViewThatFits(in: .horizontal)",
      "calendarRangeNavigation",
      "calendarPresentationPicker",
      "calendarPresentationMenu",
      "compactCalendarPresentationMenu",
      "calendarUtilityControls",
      "compactViewModeMenu",
      "model.shiftCalendarRange(-1)",
      "model.shiftCalendarRange(1)",
      "model.selectCalendarToday()",
      "\"calendar-presentation\"",
      "\"compact-view-mode-menu\"",
    ] {
      XCTAssertTrue(planner.contains(marker), "Missing calendar toolbar marker: \(marker)")
    }

    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    for marker in [
      "macCalendarPresentationMenu",
      "macCalendarDateControls",
      "model.shiftCalendarRange(-1)",
      "model.shiftCalendarRange(1)",
      "model.selectCalendarToday()",
      "\"calendar-range-title\"",
      "\"calendar-previous\"",
      "\"calendar-next\"",
    ] {
      XCTAssertTrue(root.contains(marker), "Missing macOS calendar toolbar marker: \(marker)")
    }

    let model = try source("Sources/KshiftUI/AppModel.swift")
    for marker in [
      "@Published public var calendarPresentation",
      "public var calendarRangeTitle",
      "public func shiftCalendarRange",
      "public func selectCalendarToday",
      "PlannerCalendarProjection.days(",
    ] {
      XCTAssertTrue(model.contains(marker), "Missing calendar model marker: \(marker)")
    }

    XCTAssertTrue(
      try source("Sources/KshiftUI/PlannerViewPreferences.swift").contains("calendarPresentation"),
      "Calendar presentation must persist in PlannerViewPreferences"
    )
    XCTAssertTrue(
      try source("Sources/KshiftUI/RuntimeEnvironment.swift").contains("KSHIFT_INITIAL_CALENDAR_PRESENTATION"),
      "Calendar presentation must be selectable for deterministic evidence fixtures"
    )
  }

  func testAppleCalendarDayWorkspaceUsesTimelineInspectorAndMiniMonth() throws {
    let inspector = try source("Sources/KshiftUI/CalendarDayInspector.swift")
    for marker in [
      "struct PlannerCalendarDayWorkspace",
      "presentation: .day",
      "opensDetailsOnTap: false",
      "onSelectTask:",
      "struct PlannerCalendarDayInspector",
      "calendar-day-inspector",
      "calendar-day-mini-month",
      "compactDisplayedDays",
      "miniMonthPointerTarget: CGFloat = 32",
      "usesExpandedTouchTargets ? 44 : miniMonthPointerTarget",
      "horizontalSizeClass ==",
      "calendar-day-inspector-empty",
      "未选择事项",
      "calendar-day-inspector-event",
      "calendar-day-inspector-title",
      "calendar-day-inspector-details",
      "KshiftMarkdownText(",
      "markdownEditDraft",
      "InspectorPriorityPlate(priority: task.priority)",
      "InspectorStatusLabel(status: task.status)",
      "inspectorFormRow(\"负责人\")",
      "inspectorFormRow(\"全天\")",
      "inspectorFormRow(\"开始\")",
      "inspectorFormRow(\"结束\")",
      "inspectorFormRow(\"标签\")",
      "calendar-day-inspector-open-detail",
      "calendar-day-inspector-edit",
      "PlannerCalendarDayInspectorSheet",
      "compactInspectorBinding",
    ] {
      XCTAssertTrue(inspector.contains(marker), "Missing Apple Calendar day inspector marker: \(marker)")
    }

    let priorityPlate = inspector
      .components(separatedBy: "private struct InspectorPriorityPlate: View")
      .last?
      .components(separatedBy: "private struct InspectorStatusLabel: View")
      .first ?? ""
    XCTAssertTrue(priorityPlate.contains("Text(priority.code)"), "Priority preview must use P0-P3 codes")
    XCTAssertTrue(priorityPlate.contains("priority.tint.opacity(0.14)"))
    XCTAssertTrue(priorityPlate.contains("Capsule(style: .continuous)"))

    let statusLabel = inspector
      .components(separatedBy: "private struct InspectorStatusLabel: View")
      .last?
      .components(separatedBy: "private struct CalendarInspectorFormRowStyle: LabeledContentStyle")
      .first ?? ""
    XCTAssertTrue(statusLabel.contains("Text(status.title)"))
    XCTAssertFalse(statusLabel.contains(".background("), "Status preview must not reuse the priority plate")
    XCTAssertFalse(statusLabel.contains("Capsule"), "Status preview must stay a borderless semantic icon + label")

    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    for marker in [
      "opensDetailsOnTap",
      "onSelectTask",
      "if presentation == .day",
      "private func selectOnly()",
      "TapGesture(count: 2)",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing Apple Calendar day timeline marker: \(marker)")
    }

    let fieldMarkers = ["优先级", "状态", "负责人", "全天", "开始", "结束", "标签"]
    var searchStart = inspector.startIndex
    for field in fieldMarkers {
      let marker = "inspectorFormRow(\"\(field)\")"
      guard let range = inspector.range(
        of: marker,
        range: searchStart..<inspector.endIndex
      ) else {
        XCTFail("Missing ordered day-inspector form field: \(field)")
        return
      }
      searchStart = range.upperBound
    }
    if let markdownRange = inspector.range(of: "markdownPreview(task)") {
      XCTAssertLessThan(
        markdownRange.lowerBound,
        inspector.range(of: "inspectorFormRow(\"优先级\")")?.lowerBound ?? inspector.endIndex,
        "Markdown description preview must appear before metadata rows"
      )
    } else {
      XCTFail("Missing Markdown description preview")
    }
    XCTAssertGreaterThanOrEqual(
      inspector.components(separatedBy: ".taskEditorPopover(").count - 1,
      2,
      "Both Markdown preview and explicit Edit action must open anchored Task Editor popovers"
    )


    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    XCTAssertTrue(calendar.contains("case .day:\n                PlannerCalendarDayWorkspace(model: model)"))

    let peopleSchedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleCalendarView.swift")
    XCTAssertTrue(peopleSchedule.contains("case .day:\n                PlannerCalendarDayWorkspace(model: model)"))
    XCTAssertTrue(peopleSchedule.contains("case .week, .multiDay:\n                PeopleScheduleDayColumnsView("))
  }

  func testCalendarEventPresetsAndAppleCalendarFormCoverDayAndWeekEntryPoints() throws {
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let policy = try source("Sources/KshiftUI/TaskEventSchedule.swift")
    let presentation = try source("Sources/KshiftUI/CalendarPresentation.swift")
    let model = try source("Sources/KshiftUI/AppModel.swift")
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let creation = try source("Sources/KshiftUI/TaskCreationButton.swift")

    for marker in [
      "LabeledContent(\"全天\")",
      "LabeledContent(\"开始\")",
      "LabeledContent(\"结束\")",
      "Toggle(\"全天\", isOn: allDayBinding)",
      ".toggleStyle(.checkbox)",
      "task-all-day",
      "task-event-start",
      "task-event-end",
      "task-event-start-time",
      "task-event-end-time",
      "TaskEventDateButton(",
      "private func eventTimeMenu(",
      ".datePickerStyle(.graphical)",
      "TaskEventSchedulePolicy.startTimeOptions",
      "TaskEventSchedulePolicy.endDurationOptions",
      "PlannerCalendarTimeLayout.clockLabel",
      "TaskEventSchedulePolicy.startDateTime",
      "TaskEventSchedulePolicy.endDateTime",
      "TaskEventSchedulePolicy.defaultTimedBlock",
      "private var eventDateTimeLayout: AnyLayout",
      "AnyLayout(VStackLayout(alignment: .leading, spacing: 6))",
      "PlannerCalendarTimeLayout.compactDurationLabel",
      "task-event-duration",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing Apple Calendar event form marker: \(marker)")
    }
    for marker in [
      "enum TaskEventSchedulePolicy",
      "static let defaultDurationMinutes = 60",
      "static let suggestedDurations",
      "static let minuteStep = 15",
      "static func startTimeOptions",
      "static func endDurationOptions",
      "private static func prioritizing(",
      "static func snappedMinute",
      "static func defaultTimedBlock",
      "static func startDateTime",
      "static func endDateTime",
      "static func wallClockMinutes",
      "static func inclusiveEndDay",
    ] {
      XCTAssertTrue(policy.contains(marker), "Missing shared event schedule policy marker: \(marker)")
    }
    for marker in [
      "public var newEventDefaultsToAllDay",
      "case .day, .threeDay: false",
      "case .week, .month, .list: true",
    ] {
      XCTAssertTrue(presentation.contains(marker), "Missing view-based new-event preset marker: \(marker)")
    }
    for marker in [
      "public func newCalendarEventDraft",
      "public func presentNewCalendarEvent",
      "public func presentNewTaskForCurrentView",
      "public func newTaskDraftForCurrentView",
      "TaskEventSchedulePolicy.defaultTimedBlock",
      "calendarPresentation.newEventDefaultsToAllDay",
    ] {
      XCTAssertTrue(model.contains(marker), "Missing event preset model marker: \(marker)")
    }
    for marker in [
      "model.newCalendarEventDraft(",
      "model.newTaskDraft(",
      "timeBlock: TaskTimeBlock(",
      "SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))",
      "PlannerCalendarDraftTimeBlock(",
      "calendar-all-day-create-",
      "双击空白时段新建时间块，双击全天区域新建全天事件",
      "TaskCreationButton(",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing day/week event preset entry marker: \(marker)")
    }
    XCTAssertTrue(calendar.contains("TaskCreationButton("))
    XCTAssertTrue(calendar.contains(".taskEditorPopover("))
    XCTAssertEqual(
      root.components(separatedBy: "model.presentNewTaskForCurrentView(assigneeIDs: [])").count - 1,
      2,
      "Both macOS and compact toolbars must use the current-view new-event preset"
    )
    XCTAssertTrue(creation.contains("model.newTaskDraftForCurrentView(assigneeIDs: assigneeIDs, date: date)"))
  }

  func testCalendarTimelineExposesTimeBlockContractAndAuthoritativeWrites() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    for marker in [
      "struct PlannerCalendarTimelineView",
      "PlannerCalendarTimeLayout.timedSegments",
      "PlannerCalendarTimeLayout.overlapLayout",
      "SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))",
      "DragGesture(minimumDistance: 6)",
      "highPriorityGesture",
      "TimelineView(.periodic(from: .now, by: 60))",
      "allDayTasks",
      "model.moveTimeBlock(",
      "model.resizeTimeBlock(",
      "model.setTimeBlock(",
      "model.clearTimeBlock(",
      "calendar-time-block-",
      "calendar-all-day-task-",
      "calendar-all-day-create-",
      "calendar-time-block-draft-",
      "calendar-all-day-draft-",
      "PlannerCalendarDraftTimeBlock(",
      "PlannerCalendarAllDayDraftChip(",
      "draftTimeBlock(days: days, columnWidth: columnWidth)",
      "createTimedDraft(",
      "createAllDayDraft(for:",
      "model.newCalendarEventDraft(",
      "model.newTaskDraft(",
      "TaskEventSchedulePolicy.defaultDurationMinutes",
      "TaskCreationButton(",
      "taskEditorPopover",
      "双击空白时段新建时间块，双击全天区域新建全天事件",
      "calendar-timeline-empty",
      "compactTimeLabel",
      "timeLabelView",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing time-block timeline marker: \(marker)")
    }

    let layout = try source("Sources/KshiftUI/CalendarTimeLayout.swift")
    for marker in [
      "struct PlannerTimedSegment",
      "struct PlannerSegmentLayout",
      "struct PlannerCalendarTimeListEntry",
      "static func overlapLayout",
      "static func timedSegments",
      "static func allDayTasks",
      "static func listSections",
      "static func timeRangeLabel",
      "static func durationLabel",
      "static func compactDurationLabel",
    ] {
      XCTAssertTrue(layout.contains(marker), "Missing time-block layout marker: \(marker)")
    }

    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    for marker in [
      "PlannerCalendarTimelineView(",
      "PlannerCalendarTimeLayout.occurrences(",
      "PlannerCalendarTimeLayout.listSections(",
      "model.moveCalendarTask(",
      "calendar-month-task-",
      "calendar-list-task-",
    ] {
      XCTAssertTrue(calendar.contains(marker), "Missing calendar time-block integration marker: \(marker)")
    }

    let model = try source("Sources/KshiftUI/AppModel.swift")
    for marker in [
      "public func moveTimeBlock(",
      "public func resizeTimeBlock(",
      "public func clearTimeBlock(",
      "public func setTimeBlock(",
      "public func moveCalendarTask(",
      "currentProjectMinuteOfDay",
      "clearTimeBlock: clearTimeBlock",
      "plannedDate: KshiftDate.isoString",
    ] {
      XCTAssertTrue(model.contains(marker), "Missing AppModel time-block marker: \(marker)")
    }

    let coreModels = try source("Sources/KshiftCore/Models.swift")
    for marker in [
      "public var endMinute",
      "public let plannedOn: String?",
      "public var timeBlockDate",
      "public let plannedDate: String?",
      "case plannedDate = \"planned_date\"",
    ] {
      XCTAssertTrue(coreModels.contains(marker), "Missing Swift Core time-block marker: \(marker)")
    }

    let rustClient = try source("Sources/KshiftCore/RustClient.swift")
    XCTAssertTrue(rustClient.contains("value.plannedDate ?? value.startDate ?? value.dueDate"))
    XCTAssertTrue(rustClient.contains("plannedOn: task.plannedOn"))
  }

  func testCalendarEventsAndSlotsUseAnchoredTaskPopoversInsteadOfSheets() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    let inspector = try source("Sources/KshiftUI/CalendarDayInspector.swift")
    let taskEditor = try source("Sources/KshiftUI/TaskEditorView.swift")
    let creation = try source("Sources/KshiftUI/TaskCreationButton.swift")
    let root = try source("Sources/KshiftUI/KshiftRootView.swift")
    let model = try source("Sources/KshiftUI/AppModel.swift")

    for marker in [
      "@State private var newTimedEventDraft: TaskDraft?",
      "@State private var newAllDayDraft: TaskDraft?",
      "SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))",
      "createTimedDraft(",
      "createAllDayDraft(for:",
      "PlannerCalendarDraftTimeBlock(",
      "PlannerCalendarAllDayDraftChip(",
      "draft: $newTimedEventDraft",
      "draft: $newAllDayDraft",
      "newTimedEventDraft = draft",
      "newAllDayDraft = draft",
      "private struct PlannerCalendarAllDayChip: View",
      "private struct PlannerCalendarTimeBlock: View",
      "private func openEditor()",
      "TaskCreationButton(",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing calendar anchored-popover marker: \(marker)")
    }

    XCTAssertFalse(timeline.contains("newTimedEventAnchor"))
    XCTAssertFalse(timeline.contains("newAllDayAnchor"))
    XCTAssertFalse(timeline.contains("attachmentAnchor: .point("))

    let block = timeline.components(separatedBy: "private struct PlannerCalendarTimeBlock: View {").last ?? ""
    XCTAssertTrue(
      block.contains("if opensDetailsOnTap {\n                    openEditor()\n                } else {\n                    selectOnly()\n                }"),
      "Time-block single click must open the anchored quick-edit popover"
    )
    XCTAssertFalse(block.contains("if opensDetailsOnTap {\n                    openDetails()\n                } else {\n                    selectOnly()\n                }"))
    XCTAssertTrue(block.contains("Button(\"打开详情\") {\n                    model.presentDetails(task)"), "Explicit details menu action must keep the full detail sheet")
    XCTAssertTrue(block.contains("Button(\"编辑时间块\")"))
    XCTAssertTrue(block.contains("openEditor()"))
    XCTAssertTrue(block.contains(".taskEditorPopover("))
    XCTAssertTrue(block.contains("arrowEdge: .leading"))

    let allDayChip = timeline
      .components(separatedBy: "private struct PlannerCalendarAllDayChip: View {")
      .last?
      .components(separatedBy: "private struct PlannerCalendarTimeBlock: View {")
      .first ?? ""
    XCTAssertTrue(allDayChip.contains("editDraft = model.editDraft(for: task)"))
    XCTAssertTrue(allDayChip.contains(".taskEditorPopover(model: model, draft: $editDraft, arrowEdge: .top)"))
    XCTAssertTrue(allDayChip.contains("Button(\"打开详情\")"))
    XCTAssertFalse(allDayChip.contains("model.presentEdit("))

    for marker in [
      "struct TaskEditorPopoverModifier",
      "let attachmentAnchor: PopoverAttachmentAnchor",
      "attachmentAnchor: attachmentAnchor",
      "attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds)",
      ".presentationCompactAdaptation(.popover)",
    ] {
      XCTAssertTrue(taskEditor.contains(marker), "Missing anchored popover modifier marker: \(marker)")
    }

    for marker in [
      "editDraft = model.editDraft(for: task)",
      ".taskEditorPopover(",
      "arrowEdge: .trailing",
      "model.presentDetails(task)",
    ] {
      XCTAssertTrue(inspector.contains(marker), "Missing day-inspector popover marker: \(marker)")
    }
    XCTAssertFalse(inspector.contains("model.presentEdit("))

    for marker in [
      "monthEditBinding(for: occurrenceKey)",
      "listEditBinding(for: occurrenceKey)",
      ".taskEditorPopover(",
      "TaskCreationButton(",
      "Button(\"打开详情\")",
    ] {
      XCTAssertTrue(calendar.contains(marker), "Missing month/list anchored-popover marker: \(marker)")
    }
    XCTAssertFalse(calendar.contains("model.presentNewCalendarEvent("))
    XCTAssertFalse(calendar.contains("model.presentEdit("))

    XCTAssertTrue(creation.contains(".taskEditorPopover("))
    XCTAssertFalse(creation.contains("presentation: .popover"))
    XCTAssertFalse(root.contains("presentation: .popover"))
    XCTAssertEqual(
      root.components(separatedBy: ".taskEditorPopover(").count - 1,
      2,
      "Both macOS and compact toolbar new-task triggers must use the shared anchored popover modifier"
    )
    XCTAssertFalse(timeline.contains("model.presentNewTask("))
    XCTAssertFalse(timeline.contains("model.presentNewCalendarEvent("))
    XCTAssertFalse(timeline.contains("model.presentEdit("))
    XCTAssertFalse(model.contains("public func presentEdit("))
  }

  func testCalendarBlankAreaDoubleClickShowsDraftCardsAnchoredToEditor() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")

    for marker in [
      "SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))",
      "SpatialTapGesture(count: 2)",
      "private func createTimedDraft(",
      "private func createAllDayDraft(for day: Date)",
      "PlannerCalendarTimeLayout.snapStartMinute(",
      "durationMinutes: TaskEventSchedulePolicy.defaultDurationMinutes",
      "model.newTaskDraft(",
      "forcedAllDay: true",
      "private func draftTimeBlock(",
      "draft: $newTimedEventDraft",
      "draft: $newAllDayDraft",
      "arrowEdge: .leading",
      "arrowEdge: .top",
      "calendar-time-block-draft-",
      "calendar-all-day-draft-",
      "newTimedEventDraft == nil",
      "双击空白时段新建时间块，双击全天区域新建全天事件",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing blank-area double-click draft marker: \(marker)")
    }
    XCTAssertFalse(timeline.contains("SpatialTapGesture(coordinateSpace: .named(timeSpaceName))"))
    XCTAssertFalse(timeline.contains("attachmentAnchor: .point("))

    let timedDraft = timeline
      .components(separatedBy: "private struct PlannerCalendarDraftTimeBlock: View {")
      .last?
      .components(separatedBy: "private struct PlannerCalendarAllDayChip: View {")
      .first ?? ""
    for marker in [
      "PlannerCalendarTaskSurface.fillOpacity(",
      "isSelectedOrFocused: true",
      "draft.priority.tint.opacity(fillOpacity)",
      ".fill(draft.priority.tint)",
      "draft.status.symbol",
      "PlannerCalendarTaskSurface.timeBlockSpineWidth(",
      "calendar-time-block-draft-",
    ] {
      XCTAssertTrue(timedDraft.contains(marker), "Missing draft timed task card marker: \(marker)")
    }

    let allDayDraft = timeline
      .components(separatedBy: "private struct PlannerCalendarAllDayDraftChip: View {")
      .last?
      .components(separatedBy: "private struct PlannerCalendarDraftTimeBlock: View {")
      .first ?? ""
    for marker in [
      "PlannerCalendarTaskSurface.fillOpacity(",
      "isSelectedOrFocused: true",
      "draft.priority.tint.opacity(fillOpacity)",
      ".fill(draft.priority.tint)",
      "draft.status.symbol",
      "PlannerCalendarTaskSurface.allDaySpineWidth(",
      "calendar-all-day-draft-",
    ] {
      XCTAssertTrue(allDayDraft.contains(marker), "Missing draft all-day task card marker: \(marker)")
    }
  }

  func testCalendarTimeBlocksUseNativeFillFocusWithoutSystemFocusRing() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    for marker in [
      "@FocusState private var isFocused: Bool",
      "private var isSelectedOrFocused: Bool",
      "isSelected || isFocused",
      ".focused($isFocused)",
      ".focusEffectDisabled()",
      ".accessibilityAddTraits(isSelected ? .isSelected : [])",
      "PlannerCalendarTaskSurface.fillOpacity(",
      "task.priority.tint.opacity(fillOpacity)",
      "AnyShapeStyle(task.priority.tint.opacity(0.26))",
      ".fill(task.priority.tint)",
      "PlannerCalendarTaskSurface.timeBlockSpineWidth(",
      "Color.primary.opacity(0.82)",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing Apple Calendar native focus treatment marker: \(marker)")
    }

    let block = timeline.components(separatedBy: "private struct PlannerCalendarTimeBlock: View {").last ?? ""
    XCTAssertTrue(
      block.contains("PlannerCalendarTaskSurface.fillOpacity("),
      "Focused/selected time blocks must use the shared priority surface emphasis"
    )
    XCTAssertTrue(
      block.contains("PlannerCalendarTaskSurface.timeBlockSpineWidth("),
      "Focused/selected time blocks must widen the left priority bar"
    )
    XCTAssertTrue(block.contains("isHovering: isPointerHovering"))
    XCTAssertFalse(
      block.contains("task.status.tint.opacity(fillOpacity)"),
      "Task block plate color must come from priority, not completion status"
    )
    XCTAssertFalse(
      block.contains(".fill(task.status.tint)"),
      "Task block spine must come from priority, not completion status"
    )
    XCTAssertTrue(
      block.contains(".foregroundStyle(task.status.tint)"),
      "Status symbol must retain its status semantics while the plate expresses priority"
    )
    XCTAssertFalse(
      block.contains("@State private var isSelected = false"),
      "Time-block selection must come from the parent segment, not stale local state"
    )
    XCTAssertFalse(
      block.contains("isHovered || isPointerHovering || isSelected ? 0.52 : 0.28"),
      "Focusing a time block must not intensify its outer stroke"
    )
    XCTAssertFalse(block.contains("focusEffectDisabled(false)"))
  }

  func testCalendarTaskSurfacesUsePriorityColorWhileStatusRemainsSemanticIcon() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    let peopleSchedule = try source("Sources/KshiftUI/PeopleSchedule/PeopleScheduleCalendarView.swift")

    let allDayChip = timeline
      .components(separatedBy: "private struct PlannerCalendarAllDayChip: View {")
      .last?
      .components(separatedBy: "private struct PlannerCalendarTimeBlock: View {")
      .first ?? ""
    XCTAssertTrue(allDayChip.contains("task.priority.tint.opacity(fillOpacity)"))
    XCTAssertTrue(allDayChip.contains(".fill(task.priority.tint)"))
    XCTAssertTrue(allDayChip.contains("PlannerCalendarTaskSurface.allDaySpineWidth("))
    XCTAssertTrue(allDayChip.contains(".focusEffectDisabled()"))
    XCTAssertFalse(allDayChip.contains("strokeBorder(Color.accentColor.opacity(0.65))"))
    XCTAssertFalse(allDayChip.contains("task.status.tint.opacity("))
    XCTAssertFalse(allDayChip.contains(".fill(task.status.tint)"))
    XCTAssertTrue(allDayChip.contains(".foregroundStyle(task.status.tint)"))

    XCTAssertTrue(calendar.contains("task.priority.tint.opacity(task.priority == .low ? 0.09 : 0.14)"))
    XCTAssertTrue(calendar.contains(".fill(task.priority.tint)"))
    XCTAssertFalse(calendar.contains("task.status.tint.opacity("))
    XCTAssertFalse(calendar.contains(".fill(task.status.tint)"))

    let scheduleChip = peopleSchedule
      .components(separatedBy: "private struct ScheduleCalendarTaskChip: View")
      .last ?? ""
    XCTAssertTrue(scheduleChip.contains("if task.priority == .low"))
    XCTAssertTrue(scheduleChip.contains("return task.priority.tint.opacity("))
    XCTAssertFalse(scheduleChip.contains("return task.status.tint.opacity("))
  }

  func testTaskEditorOmitsInlineRecentHistoryWhileKeepingExplicitHistoryEntry() throws {
    let editor = try source("Sources/KshiftUI/TaskEditorView.swift")
    for forbidden in [
      "最近历史",
      "recentHistoryText",
      "task-detail-history-summary",
    ] {
      XCTAssertFalse(
        editor.contains(forbidden),
        "Task editor must not reintroduce inline recent history marker: \(forbidden)"
      )
    }
    for marker in [
      ".accessibilityIdentifier(\"task-history-button\")",
      "private var taskHistoryPopover: some View",
      "Text(\"任务历史\")",
      "taskHistoryPopover",
      "if let currentTask, !currentTask.history.isEmpty",
      "Text(\"暂无历史记录\")",
    ] {
      XCTAssertTrue(
        editor.contains(marker),
        "Explicit Sheet history entry must remain available: \(marker)"
      )
    }
  }

  func testTaskEditorPlacesRepeatTravelAndAlertInOneNativeRow() throws {
    let editor = try source("Sources/KshiftUI/TaskEditorView.swift")
    for marker in [
      "usesInlineCalendarOptionsRow",
      "inlineCalendarOptionsRow",
      "task-calendar-options-row",
      "repeatMenu(showsChevron: false)",
      "travelTimeMenu(showsChevron: false)",
      "reminderMenu(compactSummary: true, showsChevron: false)",
      "TaskRepeatPolicy.options",
      "TaskTravelPolicy.options",
      "TaskReminderPolicy.options",
      "customCalendarOption = .repeatRule",
      "customCalendarOption = .travelTime",
      "customCalendarOption = .reminder",
      "Label(\"自定义…\"",
      "maxWidth: showsChevron ? 320 : nil",
      "TaskCalendarOptionCustomEditorView",
      "task-calendar-option-custom-editor",
      "task-repeat-custom-interval",
      "task-repeat-custom-unit",
      "task-travel-custom-minutes",
      "task-reminder-custom-minutes",
      "task-calendar-option-custom-save",
      "arrow.2.squarepath",
      "car.fill",
      "bell.fill",
      "task-repeat",
      "task-travel-time",
      "task-reminder",
      "LabeledContent(\"重复\")",
      "LabeledContent(\"路程时间\")",
      "LabeledContent(\"提醒\")",
      "if usesInlineCalendarOptionsRow",
      "menuStyle(.button)",
      "menuIndicator(.hidden)",
      "Toggle(option.title",
    ] {
      XCTAssertTrue(editor.contains(marker), "Missing native calendar-options marker: \(marker)")
    }
    let optionsRow = editor
      .components(separatedBy: "private var inlineCalendarOptionsRow: some View {")
      .last?
      .components(separatedBy: "private func repeatMenu(")
      .first ?? ""
    XCTAssertTrue(optionsRow.contains("HStack(spacing: 0)"))
    XCTAssertTrue(optionsRow.contains("Divider()"))
    XCTAssertTrue(optionsRow.contains(".frame(height: 16)"))
    XCTAssertTrue(optionsRow.contains(".padding(.horizontal, 6)"))
    XCTAssertTrue(optionsRow.contains("Spacer(minLength: 0)"))
    XCTAssertTrue(optionsRow.contains("repeatMenu(showsChevron: false)"))
    XCTAssertTrue(optionsRow.contains("travelTimeMenu(showsChevron: false)"))
    XCTAssertTrue(optionsRow.contains("reminderMenu(compactSummary: true, showsChevron: false)"))
  }

  func testCalendarRendersTravelTimeBlockAndCompactBadges() throws {
    let timeline = try source("Sources/KshiftUI/CalendarTimelineView.swift")
    for marker in [
      "PlannerCalendarTravelTimeBlock",
      "PlannerTravelTimeHatch",
      "PlannerCalendarTravelBadge",
      "travelTimeBlock(item, columnWidth: columnWidth)",
      "PlannerCalendarTravelLayout.block(for: item.layout.segment)",
      "行程时间 \\(travel)",
      "configuredDurationMinutes",
    ] {
      XCTAssertTrue(timeline.contains(marker), "Missing travel time timeline marker: \(marker)")
    }
    let layout = try source("Sources/KshiftUI/CalendarTimeLayout.swift")
    for marker in [
      "struct PlannerCalendarTravelBlock",
      "enum PlannerCalendarTravelLayout",
      "visibleStartMinute: visibleStart",
      "isClipped: rawStart < 0",
      "static func travelLabel(for task: TaskItem)",
    ] {
      XCTAssertTrue(layout.contains(marker), "Missing travel time layout marker: \(marker)")
    }
    let calendar = try source("Sources/KshiftUI/CalendarView.swift")
    for marker in [
      "PlannerCalendarTravelBadge(minutes: travel, compact: true)",
      "PlannerCalendarTravelBadge(minutes: travel, compact: false)",
      "calendarTravelAccessibilitySuffix(for: task)",
    ] {
      XCTAssertTrue(calendar.contains(marker), "Missing travel time month/list marker: \(marker)")
    }
    let inspector = try source("Sources/KshiftUI/CalendarDayInspector.swift")
    XCTAssertTrue(inspector.contains("inspectorFormRow(\"行程\")"))
  }

  func testMobileIOSShellConvergesNavigationAndCalendarAccessories() throws {
    let shell = try source("Sources/KshiftUI/Mobile/MobileShellView.swift")
    XCTAssertTrue(shell.contains("private var mobileTabBar"))
    XCTAssertTrue(shell.contains("mobile-overflow-menu"))
    XCTAssertTrue(shell.contains("mobile-search-button"))
    XCTAssertTrue(shell.contains("MobileGlassCapsule"))
    XCTAssertTrue(shell.contains("MobileGlassActionGroup"))
    XCTAssertTrue(shell.contains("mobile-navigation-actions"))
    XCTAssertTrue(shell.contains("contextIdentityIcon"))
    XCTAssertTrue(shell.contains("square.stack.3d.up.fill"))
    XCTAssertTrue(shell.contains("frame(maxWidth: 348)"))
    XCTAssertFalse(shell.contains("background(.bar)"))
    XCTAssertFalse(shell.contains("ProjectTabBar"))
    XCTAssertFalse(shell.contains("SummaryStrip"))
    XCTAssertFalse(shell.contains("macWorkspaceToolbar"))

    if let barStart = shell.range(of: "private var standardNavigationBar: some View"),
       let barEnd = shell.range(of: "private var searchButton: some View") {
        let standardBar = String(shell[barStart.lowerBound..<barEnd.lowerBound])
        XCTAssertTrue(standardBar.contains("contextButton"))
        XCTAssertTrue(standardBar.contains("MobileGlassActionGroup"))
        XCTAssertFalse(
            standardBar.contains("MobileGlassCapsule"),
            "The project context must stay outside any glass capsule."
        )
    } else {
        XCTFail("Could not isolate standardNavigationBar source.")
    }

    if let contextStart = shell.range(of: "private var contextButton: some View"),
       let contextEnd = shell.range(of: "private var contextIdentityIcon: some View") {
        let context = String(shell[contextStart.lowerBound..<contextEnd.lowerBound])
        XCTAssertTrue(context.contains("contextIdentityIcon"))
        XCTAssertTrue(context.contains("Text(contextPrimaryTitle)"))
        XCTAssertFalse(context.contains("Text(contextSecondaryTitle)"))
        XCTAssertFalse(context.contains("VStack"))
        XCTAssertFalse(context.contains("Circle()"))
    } else {
        XCTFail("Could not isolate contextButton source.")
    }

    let glassChrome = try source("Sources/KshiftUI/Mobile/MobileGlassChrome.swift")
    XCTAssertTrue(glassChrome.contains("struct MobileGlassActionGroup"))
    XCTAssertTrue(glassChrome.contains("fillsWidth: false"))
    XCTAssertTrue(glassChrome.contains("GlassEffectContainer"))
    XCTAssertTrue(glassChrome.contains(".glassEffect("))
    XCTAssertTrue(glassChrome.contains(".regular.interactive()"))
    XCTAssertTrue(glassChrome.contains("Capsule(style: .continuous)"))
    XCTAssertTrue(glassChrome.contains("reduceTransparency"))
    XCTAssertTrue(glassChrome.contains("colorSchemeContrast"))

    let schedule = try source("Sources/KshiftUI/Mobile/MobilePeopleScheduleView.swift")
    XCTAssertTrue(schedule.contains("MobileGlassToolbar"))
    XCTAssertTrue(schedule.contains("mobile-schedule-toolbar"))
    XCTAssertTrue(schedule.contains(".fixedSize(horizontal: true, vertical: false)"))
    XCTAssertTrue(schedule.contains("mobile-schedule-date-strip"))
    XCTAssertTrue(schedule.contains("mobile-schedule-presentation"))
    XCTAssertFalse(schedule.contains("periodRow"))
    XCTAssertFalse(schedule.contains("SummaryStrip"))

    let calendar = try source("Sources/KshiftUI/Mobile/MobileCalendarView.swift")
    XCTAssertTrue(calendar.contains("MobileGlassToolbar"))
    XCTAssertTrue(calendar.contains("mobile-calendar-toolbar"))
    XCTAssertTrue(calendar.contains(".fixedSize(horizontal: true, vertical: false)"))
    XCTAssertTrue(calendar.contains("MobileRangeDatePickerButton"))
    XCTAssertTrue(calendar.contains("mobile-calendar-presentation"))
    XCTAssertFalse(calendar.contains("PlannerViewMode"))
    XCTAssertFalse(calendar.contains("SummaryStrip"))

    let board = try source("Sources/KshiftUI/Mobile/MobileBoardView.swift")
    XCTAssertTrue(board.contains("MobileGlassToolbar"))
    XCTAssertTrue(board.contains("mobile-board-status-picker"))
    XCTAssertTrue(board.contains("TaskStatus.allCases"))
    XCTAssertFalse(board.contains("pickerStyle(.segmented)"))

    let editor = try source("Sources/KshiftUI/TaskEditorView.swift")
    XCTAssertTrue(editor.contains("mobile-keyboard-task-toolbar"))
    XCTAssertTrue(editor.contains("MobileMarkdownKeyboardToolbar("))
    XCTAssertTrue(editor.contains("safeAreaInset(edge: .bottom"))
    XCTAssertTrue(editor.contains("showsToolbar: false"))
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
