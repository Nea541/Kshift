import Foundation
@testable import KshiftCore
import KshiftUI
import KshiftPresentation
import XCTest

final class PlannerQueryTests: XCTestCase {
    private struct Cases: Decodable {
        struct Search: Decodable {
            let text: String
            let query: String
            let matches: Bool
        }
        let search: [Search]
        let titles: [String]
        let titleOrder: [Int]
        let timestamps: [String]
        let recentOrder: [Int]
    }

    private func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "crates/kshift-windows/fixtures/\(name).json")
        return try Data(contentsOf: url)
    }

    func testSharedWindowsPlannerQueries() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let cases = try decoder.decode(Cases.self, from: fixture("planner-parity"))
        for item in cases.search {
            XCTAssertEqual(
                PlannerQuery.matches(item.text, queryKey: PlannerQuery.searchKey(item.query)),
                item.matches, "\(item.query) in \(item.text)"
            )
        }
        XCTAssertEqual(PlannerQuery.byTitle(Array(cases.titles.indices), title: { cases.titles[$0] }), cases.titleOrder)
        XCTAssertEqual(
            PlannerQuery.recentlyUpdated(Array(cases.timestamps.indices), timestamp: { cases.timestamps[$0] }),
            cases.recentOrder
        )
    }

    @MainActor
    private func makeSnapshotModel() throws -> (AppModel, FakeKshiftClient, ProjectSnapshot, PlannerViewPreferencesStore) {
        let snapshot = try RustClient.decodeSnapshot(fixture("planner-parity-snapshot"))
        let client = FakeKshiftClient(projects: [snapshot.project], snapshots: [snapshot.project.id: snapshot])
        let preferences = PlannerViewPreferencesStore(keyPrefix: "kshift.planner-parity.\(UUID())")
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: preferences
        )
        return (model, client, snapshot, preferences)
    }

    @MainActor
    func testSharedSnapshotDeduplicatesAndFiltersCanonicallyEquivalentTags() async throws {
        let (model, _, snapshot, preferences) = try makeSnapshotModel()
        defer { preferences.remove(projectID: snapshot.project.id) }
        await model.bootstrap()

        XCTAssertEqual(model.availableTags.map { Array($0.utf8) }, [Array("CAFÉ".utf8), Array("café".utf8)])
        let forms = snapshot.tasks.prefix(2).flatMap(\.tags)
        XCTAssertNotEqual(Array(forms[0].utf8), Array(forms[1].utf8))
        for tag in forms {
            model.filter.tags = [tag]
            XCTAssertEqual(model.filteredTasks.map(\.id), snapshot.tasks.prefix(2).map(\.id))
        }
        model.filter.tags = ["CAFÉ"]
        XCTAssertEqual(model.filteredTasks.map(\.id), [snapshot.tasks[2].id])
    }

    @MainActor
    func testSharedSnapshotBoardReassignmentSendsOnlyAssigneePatchOnDueDay() async throws {
        let (model, client, snapshot, preferences) = try makeSnapshotModel()
        defer { preferences.remove(projectID: snapshot.project.id) }
        await model.bootstrap()
        let task = try XCTUnwrap(snapshot.tasks.first)
        XCTAssertEqual(task.startsOn, "2026-11-23")
        XCTAssertEqual(task.dueDate, "2026-11-25")
        XCTAssertEqual(task.assigneeIDs.count, 2)
        let target = snapshot.people[1].id
        model.selectDate(try XCTUnwrap(KshiftDate.date(from: "2026-11-25", calendar: model.projectCalendar)))
        XCTAssertTrue(model.selectedDateTasks.contains(where: { $0.id == task.id }))
        await model.reassignBoardTask(taskID: task.id, toAssigneeID: target)
        await model.reassignBoardTask(taskID: task.id, toAssigneeID: nil)

        let envelopes = await client.recordedEnvelopes
        XCTAssertEqual(envelopes.count, 2)
        for (envelope, assignees) in zip(envelopes, [[target], []]) {
            let data = try RustClient.encodeCommand(projectID: snapshot.project.id, envelope: envelope, clientID: UUID().uuidString)
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let command = try XCTUnwrap(request["command"] as? [String: Any])
            let fields = try XCTUnwrap(command["value"] as? [String: Any])
            XCTAssertEqual(request["expected_project_revision"] as? UInt64, snapshot.project.revision)
            XCTAssertEqual(command["type"] as? String, "update_task")
            XCTAssertEqual(Set(fields.keys), ["task_id", "expected_entity_version", "assignee_ids"])
            XCTAssertEqual(fields["task_id"] as? String, task.id)
            XCTAssertEqual(fields["expected_entity_version"] as? UInt64, task.version)
            XCTAssertEqual(fields["assignee_ids"] as? [String], assignees)
        }
    }
}
