import XCTest
@testable import KshiftUI

final class TaskTagTests: XCTestCase {
    func testTagInputSplitsAndTrimsValues() {
        XCTAssertEqual(
            TaskTagValues.normalized(" launch, 审核，review\n final "),
            ["launch", "审核", "review", "final"]
        )
    }

    func testAddingTagsRemovesEmptyValuesAndCaseInsensitiveDuplicates() {
        XCTAssertEqual(
            TaskTagValues.adding("Launch, review, , REVIEW, launch", to: ["launch"]),
            ["launch", "review"]
        )
    }

    func testKeyboardAndFormShareTagOptionsIncludingUnsavedTags() {
        let options = TaskTagValues.options(available: ["launch", "review"], selected: ["LAUNCH", "alpha"])
        XCTAssertEqual(options, ["alpha", "launch", "review"])
        XCTAssertTrue(TaskTagValues.contains("launch", in: ["LAUNCH"]))
    }

    func testTogglingTagAddsAndRemovesCaseInsensitively() {
        XCTAssertEqual(TaskTagValues.toggling(" review ", in: ["launch"]), ["launch", "review"])
        XCTAssertEqual(TaskTagValues.toggling("REVIEW", in: ["launch", "review"]), ["launch"])
        XCTAssertEqual(TaskTagValues.toggling("   ", in: ["launch"]), ["launch"])
    }
}
