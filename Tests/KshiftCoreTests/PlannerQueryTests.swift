import Foundation
import KshiftCore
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

    func testSharedWindowsPlannerQueries() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "crates/kshift-windows/fixtures/planner-parity.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let cases = try decoder.decode(Cases.self, from: Data(contentsOf: fixture))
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
}
