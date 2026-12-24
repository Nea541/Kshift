import Foundation
import XCTest
@testable import KshiftUI

final class TableViewRemovalTests: XCTestCase {
    func testPlannerViewModeContainsOnlyRetainedTopLevelModesInOrder() {
        XCTAssertEqual(
            PlannerViewMode.allCases.map(\.rawValue),
            ["people_schedule", "work_list", "board", "calendar"]
        )
        XCTAssertNil(PlannerViewMode(rawValue: "table"))
    }

    func testLegacyTablePreferencesFallbackAndPreserveSupportedAnchors() throws {
        let legacy = Data(
            #"{"viewMode":"table","viewScrollAnchors":["table","legacy-task","board","board-task","calendar","2026-12-24"]}"#.utf8
        )
        let decoded = try JSONDecoder().decode(PlannerViewPreferences.self, from: legacy)

        XCTAssertEqual(decoded.viewMode, .peopleSchedule)
        XCTAssertEqual(decoded.viewScrollAnchors, [
            .board: "board-task",
            .calendar: "2026-12-24",
        ])

        let roundTrip = try JSONDecoder().decode(
            PlannerViewPreferences.self,
            from: JSONEncoder().encode(
                PlannerViewPreferences(
                    viewMode: .board,
                    viewScrollAnchors: [.board: "board-task", .calendar: "2026-12-24"]
                )
            )
        )
        XCTAssertEqual(roundTrip.viewMode, .board)
        XCTAssertEqual(roundTrip.viewScrollAnchors, decoded.viewScrollAnchors)
    }

    func testPlannerUIAndMenuRemoveTopLevelTableMode() throws {
        let appModel = try source("Sources/KshiftUI/AppModel.swift")
        let planner = try source("Sources/KshiftUI/PlannerView.swift")
        let root = try source("Sources/KshiftUI/KshiftRootView.swift")
        let macOSMenu = try source("Apps/KshiftMacOS/KshiftMacOSApp.swift")
        let repositoryRoot = repositoryRoot()
        let taskTableView = repositoryRoot.appendingPathComponent("Sources/KshiftUI/TaskTableView.swift")

        XCTAssertFalse(appModel.contains("    case table\n"))
        XCTAssertFalse(planner.contains("TaskTableView"))
        XCTAssertFalse(root.contains("BulkActionBar"))
        XCTAssertFalse(root.contains("viewMode == .table"))
        XCTAssertFalse(macOSMenu.contains("Button(\"表格\")"))
        XCTAssertFalse(macOSMenu.contains("viewMode = .table"))
        XCTAssertFalse(macOSMenu.contains("删除选中任务"))
        XCTAssertFalse(macOSMenu.contains("清除选择"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: taskTableView.path))
    }

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRoot().appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
