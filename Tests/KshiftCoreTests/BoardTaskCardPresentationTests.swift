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

    func testTodoAndDoneUsePrimaryCompletionOnly() {
        for status in [TaskStatus.todo, .done] {
            let presentation = BoardTaskCardPresentation(
                task: makeTask(status: status),
                columnAssigneeID: "person-mia",
                people: [mia, noah]
            )
            XCTAssertNil(presentation.status, "\(status) must not repeat a secondary status control")
        }

        let progress = BoardTaskCardPresentation(
            task: makeTask(status: .inProgress),
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(progress.status?.title, "进行中")
        XCTAssertEqual(progress.status?.tone, .progress)

        let blocked = BoardTaskCardPresentation(
            task: makeTask(status: .blocked),
            columnAssigneeID: "person-mia",
            people: [mia, noah]
        )
        XCTAssertEqual(blocked.status?.title, "受阻")
        XCTAssertEqual(blocked.status?.tone, .blocked)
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

    func testCompletionControlCentersWithFirstTitleLine() {
        XCTAssertEqual(BoardTaskCardLayout.titleTopInset(forLineHeight: 22), 11)
        XCTAssertEqual(BoardTaskCardLayout.titleTopInset(forLineHeight: 32), 6)
        XCTAssertEqual(BoardTaskCardLayout.titleTopInset(forLineHeight: 56), 0)
        XCTAssertEqual(BoardTaskCardLayout.hitTarget, 44)
    }

    func testTaskCardSourceUsesHIGStructureAndPreservesStableControls() throws {
        let taskCard = try source("Sources/KshiftUI/TaskCard.swift")
        let taskCardPrefix = String(taskCard[..<taskCard.range(of: "struct AssigneeAvatarStack")!.lowerBound])

        for marker in [
            "struct BoardTaskCardPresentation",
            "@ScaledMetric(relativeTo: .headline)",
            ".padding(.top, titleTopInset)",
            "if presentation.hasMetadata",
            "private var metadataRow",
            "kshiftBoardTaskCardSurface(isSelected: isSelected)",
            ".onHover",
            ".opacity(showsMoreActions ? 1 : 0)",
            ".allowsHitTesting(showsMoreActions)",
            ".focused($isMoreActionsFocused)",
            ".accessibilityIdentifier(\"toggle-task-\\(task.id)\")",
            ".accessibilityIdentifier(\"task-notes-\\(task.id)\")",
            ".accessibilityLabel(\"任务操作\")",
            "systemImage: \"person.2\"",
        ] {
            XCTAssertTrue(taskCard.contains(marker), "TaskCard is missing HIG marker: \(marker)")
        }

        XCTAssertFalse(taskCardPrefix.contains("kshiftGlassCard()"))
        XCTAssertFalse(taskCardPrefix.contains("kshiftContentBoard()"))
        XCTAssertFalse(taskCardPrefix.contains("task.status.symbol"))
        XCTAssertFalse(taskCardPrefix.contains("AssigneeAvatarStack("))
        XCTAssertFalse(taskCardPrefix.contains("minHeight: 104"))

        let board = try source("Sources/KshiftUI/BoardView.swift")
        XCTAssertTrue(board.contains("PlannerBoardLayout.columns(from: model.filteredTasks)"))
        XCTAssertTrue(board.contains("TaskCard("))
        XCTAssertFalse(board.contains("PlannerBoardCard("))

        let theme = try source("Sources/KshiftUI/Theme.swift")
        XCTAssertTrue(theme.contains("kshiftBoardTaskCardSurface(isSelected:"))
        XCTAssertTrue(theme.contains(".glassEffect(.regular.interactive(), in: shape)"))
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
