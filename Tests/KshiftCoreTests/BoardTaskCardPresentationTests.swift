import KshiftCore
import XCTest
@testable import KshiftUI

final class BoardTaskCardPresentationTests: XCTestCase {
    private let mia = Person(id: "person-mia", name: "Mia Chen", initials: "MC", colorHex: "#0A84FF")
    private let noah = Person(id: "person-noah", name: "Noah Li", initials: "NL", colorHex: "#30D158")

    func testPersonColumnSuppressesMatchingAssigneeAndKeepsOnlySharedOwners() {
        let single = makeTask(assigneeIDs: ["person-mia"])
        let singlePresentation = BoardTaskCardPresentation(
            task: single,
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(singlePresentation.sharedAssigneeNames, [])

        let shared = makeTask(assigneeIDs: ["person-mia", "person-noah", "person-noah"])
        let sharedPresentation = BoardTaskCardPresentation(
            task: shared,
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(sharedPresentation.sharedAssigneeNames, ["Noah Li"])
    }

    func testUnassignedColumnDoesNotProjectPlaceholderAssigneeMetadata() {
        let presentation = BoardTaskCardPresentation(
            task: makeTask(assigneeIDs: []),
            columnAssigneeID: nil,
            people: [mia, noah]
        )
        XCTAssertTrue(presentation.sharedAssigneeNames.isEmpty)
    }

    func testStatusColumnCanDisplayAssigneeWithoutRepeatingCardStatusBadge() {
        let presentation = BoardTaskCardPresentation(
            task: makeTask(status: .inProgress, assigneeIDs: ["person-mia"]),
            columnAssigneeID: nil,
            people: [mia, noah]
        )
        XCTAssertEqual(presentation.priorityCode, "P2")
        XCTAssertEqual(presentation.sharedAssigneeNames, ["Mia Chen"])
        XCTAssertTrue(presentation.hasMetadata)
    }

    func testDefaultPriorityAndEmptyNotesCollapseMetadataRow() {
        let presentation = BoardTaskCardPresentation(
            task: makeTask(priority: .low, notes: " \n\t "),
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertNil(presentation.priorityCode)
        XCTAssertFalse(presentation.showsNotes)
        XCTAssertFalse(presentation.hasMetadata)
    }

    func testMeaningfulPriorityNotesAndSharedOwnerRevealMetadataRow() {
        let normal = BoardTaskCardPresentation(
            task: makeTask(priority: .medium, notes: "发布准备"),
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(normal.priorityCode, "P2")
        XCTAssertEqual(normal.priorityTone, .neutral)
        XCTAssertTrue(normal.showsNotes)
        XCTAssertTrue(normal.hasMetadata)

        let urgent = BoardTaskCardPresentation(
            task: makeTask(priority: .urgent, assigneeIDs: ["person-mia", "person-noah"]),
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(urgent.priorityCode, "P0")
        XCTAssertEqual(urgent.priorityTone, .urgent)
        XCTAssertEqual(urgent.sharedAssigneeNames, ["Noah Li"])
        XCTAssertTrue(urgent.hasMetadata)
    }

    func testActionControlsUsePlatformTargetsAndCenterWithFirstTitleLine() {
        XCTAssertEqual(BoardTaskCardLayout.touchHitTarget, 44)
        XCTAssertEqual(BoardTaskCardLayout.pointerHitTarget, 32)
        XCTAssertEqual(BoardTaskCardLayout.macOSHeadlineLineHeight, 16)
        XCTAssertEqual(BoardTaskCardLayout.iOSHeadlineLineHeight, 22)
        XCTAssertEqual(
            BoardTaskCardLayout.actionTarget(isMacOSPointer: true, isAccessibilitySize: false),
            32
        )
        XCTAssertEqual(
            BoardTaskCardLayout.actionTarget(isMacOSPointer: true, isAccessibilitySize: true),
            44
        )
        XCTAssertEqual(
            BoardTaskCardLayout.actionTarget(isMacOSPointer: false, isAccessibilitySize: false),
            44
        )

        let macOSInset = BoardTaskCardLayout.titleTopInset(
            forLineHeight: BoardTaskCardLayout.macOSHeadlineLineHeight,
            actionTarget: BoardTaskCardLayout.pointerHitTarget
        )
        XCTAssertEqual(macOSInset, 8)
        XCTAssertEqual(macOSInset + BoardTaskCardLayout.macOSHeadlineLineHeight / 2, 16)

        let iOSInset = BoardTaskCardLayout.titleTopInset(
            forLineHeight: BoardTaskCardLayout.iOSHeadlineLineHeight,
            actionTarget: BoardTaskCardLayout.touchHitTarget
        )
        XCTAssertEqual(iOSInset, 11)
        XCTAssertEqual(iOSInset + BoardTaskCardLayout.iOSHeadlineLineHeight / 2, 22)
        XCTAssertEqual(BoardTaskCardLayout.titleTopInset(forLineHeight: 32, actionTarget: 44), 6)
        XCTAssertEqual(BoardTaskCardLayout.titleTopInset(forLineHeight: 56, actionTarget: 44), 0)
    }

    func testTaskCardSourceUsesHIGStructureAndPreservesStableControls() throws {
        let taskCard = try source("Sources/KshiftUI/TaskCard.swift")
        let taskCardPrefix = String(taskCard[..<taskCard.range(of: "struct AssigneeAvatarStack")!.lowerBound])

        for marker in [
            "struct BoardTaskCardPresentation",
            "@ScaledMetric(relativeTo: .headline)",
            "scaledMacOSHeadlineLineHeight",
            "scaledIOSHeadlineLineHeight",
            ".padding(.top, titleTopInset)",
            ".padding(.trailing, actionTarget)",
            "BoardTaskCardLayout.actionTarget(",
            "if presentation.hasMetadata",
            "private var metadataRow",
            "ViewThatFits(in: .horizontal)",
            "private var sharedAssigneeSummary",
            ".fixedSize(horizontal: true, vertical: false)",
            "kshiftBoardTaskCardSurface(isSelected: isSelected)",
            ".onHover",
            ".opacity(showsMoreActions ? 1 : 0)",
            ".allowsHitTesting(showsMoreActions)",
            ".focused($isMoreActionsFocused)",
            ".accessibilityIdentifier(\"toggle-task-\\(task.id)\")",
            ".accessibilityIdentifier(\"task-notes-\\(task.id)\")",
            ".accessibilityLabel(\"任务操作\")",
            ".help(\"查看备注\")",
            ".accessibilityAction {",
            "systemImage: \"person.2\"",
        ] {
            XCTAssertTrue(taskCard.contains(marker), "TaskCard is missing HIG marker: \(marker)")
        }

        XCTAssertFalse(taskCardPrefix.contains("kshiftGlassCard()"))
        XCTAssertFalse(taskCardPrefix.contains("kshiftContentBoard()"))
        XCTAssertFalse(taskCardPrefix.contains("BoardTaskCardStatusPresentation"))
        XCTAssertFalse(taskCardPrefix.contains("statusLabel"))
        XCTAssertFalse(taskCardPrefix.contains("strikethrough"))
        XCTAssertFalse(taskCardPrefix.contains("task.status.symbol"))
        XCTAssertFalse(taskCardPrefix.contains("AssigneeAvatarStack("))
        XCTAssertFalse(taskCardPrefix.contains("minHeight: 104"))
        XCTAssertFalse(taskCardPrefix.contains("private var metadataAssignee:"))
        XCTAssertGreaterThanOrEqual(
            taskCard.components(separatedBy: "metadataAssigneeFixed").count - 1,
            2,
            "Both single-row and two-row metadata layouts must keep notes adjacent to the assignee cluster"
        )

        let board = try source("Sources/KshiftUI/BoardView.swift")
        XCTAssertTrue(board.contains("PlannerBoardLayout.columns(from: model.filteredTasks, grouping: model.desktopBoardGrouping)"))
        XCTAssertTrue(board.contains("TaskCard("))
        XCTAssertFalse(board.contains("PlannerBoardCard("))

        let theme = try source("Sources/KshiftUI/Theme.swift")
        XCTAssertTrue(theme.contains("kshiftBoardTaskCardSurface(isSelected:"))
        XCTAssertTrue(theme.contains("Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035)"))
        XCTAssertFalse(theme.contains(".glassEffect(.regular.interactive(), in: shape)"))
    }

    func testTaskCardPrimaryInteractionOpensAnchoredQuickEditorAndKeepsDetailsExplicit() throws {
        let taskCard = try source("Sources/KshiftUI/TaskCard.swift")
        let taskCardSource = String(
            taskCard[..<taskCard.range(of: "struct AssigneeAvatarStack")!.lowerBound]
        )

        XCTAssertTrue(
            taskCardSource.contains(
                "    private func openQuickEditor() {\n        guideRecorder?(.quickEdit)\n        editDraft = model.editDraft(for: task)\n    }"
            )
        )
        XCTAssertTrue(
            taskCardSource.contains(
                "        .onTapGesture {\n            if model.isTaskReadOnly {\n                model.presentDetails(task)\n            } else {\n                openQuickEditor()\n            }\n        }"
            )
        )
        XCTAssertFalse(
            taskCardSource.contains(
                "        .onTapGesture {\n            model.presentDetails(task)\n        }"
            )
        )
        XCTAssertTrue(
            taskCardSource.contains(
                ".accessibilityHint(model.isTaskReadOnly"
            )
        )
        XCTAssertTrue(
            taskCardSource.contains(
                "if model.isTaskReadOnly {\n                model.presentDetails(task)\n            } else {\n                openQuickEditor()\n            }"
            )
        )
        XCTAssertTrue(taskCardSource.contains("Button(\"查看历史和详情\") { model.presentDetails(task) }"))
        XCTAssertTrue(taskCardSource.contains(".taskEditorPopover(model: model, draft: $editDraft)"))
        XCTAssertFalse(taskCardSource.contains("attachmentAnchor: .point("))
        XCTAssertFalse(taskCardSource.contains("model.editorDraft"))
    }

    private func makeTask(
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        assigneeIDs: [String] = ["person-mia"],
        notes: String = ""
    ) -> TaskItem {
        TaskItem(
            id: "task-card-test",
            projectID: "project",
            title: "Ship brief",
            notes: notes,
            status: status,
            priority: priority,
            assigneeIDs: assigneeIDs,
            dueDate: "2026-12-13",
            position: 1_024,
            version: 1,
            updatedAt: "2026-12-13T09:00:00Z",
            updatedBy: "person-mia",
            history: []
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
