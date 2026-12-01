import XCTest
@testable import KshiftPresentation

final class KshiftPlanDepthPresentationTests: XCTestCase {
    private let mapper = KshiftPlanDepthPresentationMapper(
        locale: Locale(identifier: "zh_Hans_CN"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    func testBoardCapsNativeGlassCardsAtSix() {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: KshiftPlanDepthFilter(),
            viewerRole: .admin
        )
        let visibleTasks = presentation.columns.flatMap(\.tasks)
        XCTAssertLessThanOrEqual(
            visibleTasks.count,
            KshiftPlanDepthPresentationMapper.maximumVisibleInteractiveCards
        )
        XCTAssertGreaterThan(presentation.hiddenTaskCount, 0)
    }

    func testBoardColumnTotalsIncludeHiddenTasks() {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: KshiftPlanDepthFilter(),
            viewerRole: .admin
        )
        XCTAssertEqual(
            presentation.columns.reduce(0) { $0 + $1.totalCount },
            snapshot.tasks.count
        )
        XCTAssertEqual(
            presentation.columns.first { $0.status == .done }?.totalCount,
            snapshot.tasks.filter { $0.status == .done }.count
        )
        XCTAssertEqual(
            presentation.columns.reduce(0) { $0 + $1.tasks.count },
            KshiftPlanDepthPresentationMapper.maximumVisibleInteractiveCards
        )
    }

    func testGanttFractionsStayInsideWindowAndMarkCrossDayTasks() {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: KshiftPlanDepthFilter(),
            viewerRole: .editor
        )
        XCTAssertFalse(presentation.gantt.rows.isEmpty)
        for row in presentation.gantt.rows {
            XCTAssertGreaterThanOrEqual(row.startFraction, 0)
            XCTAssertLessThanOrEqual(row.startFraction + row.widthFraction, 1.000_001)
        }
        XCTAssertTrue(presentation.gantt.rows.contains { $0.crossDay })
    }

    func testDelayedGanttRowKeepsBaselineAndCumulativeDelay() {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: KshiftPlanDepthFilter(),
            viewerRole: .editor
        )
        let row = presentation.gantt.rows.first { $0.hasDelay }
        XCTAssertNotNil(row)
        XCTAssertEqual(row?.delayDays, 2)
        XCTAssertEqual(row?.delayLabel, "延期 2 天")
        XCTAssertNotNil(row?.extensionStartFraction)
        XCTAssertNil(row?.connectorStartFraction)
        XCTAssertTrue(row?.accessibilityLabel.contains("原计划") == true)
        XCTAssertTrue(row?.accessibilityLabel.contains("延期 2 天") == true)
    }

    func testSearchAndAssigneeFilterUseOneSnapshot() {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: KshiftPlanDepthFilter(
                searchText: "依赖环检测",
                assigneeID: KshiftPlanSampleData.zhouID
            ),
            viewerRole: .editor
        )
        let tasks = presentation.columns.flatMap(\.tasks)
        XCTAssertEqual(tasks.map(\.title), ["补齐依赖环检测"])
        XCTAssertEqual(presentation.revisionLabel, "r7")
    }

    func testReportPrintAndImageShareSourceRevision() async throws {
        let snapshot = KshiftPlanSampleData.makeSnapshot()
        let boundary = InMemoryKshiftPlanDepthBoundary(snapshot: snapshot)
        let calendar = Calendar(identifier: .gregorian)
        let range = KshiftReportRange(
            startsOn: calendar.date(byAdding: .day, value: -3, to: .now)!,
            endsOn: calendar.date(byAdding: .day, value: 7, to: .now)!
        )
        let report = try await boundary.fetchReport(
            projectID: snapshot.projectID,
            range: range
        )
        let presentation = mapper.makeReportPresentation(report)
        XCTAssertEqual(report.sourceRevision, snapshot.revision)
        XCTAssertEqual(presentation.sourceRevision, snapshot.revision)
        XCTAssertTrue(presentation.html.contains("revision \(snapshot.revision)"))
        XCTAssertEqual(report.tasks.count, presentation.rows.count)
    }
}

extension KshiftPlanDepthPresentationTests {
    func testPredictionProjectionDoesNotReuseTheFactDelayLabel() throws {
        let task = UUID(uuidString: "e0000000-0000-4000-8000-000000000003")!
        func decode(_ outcome: String) throws -> KshiftTaskPrediction.Outcome {
            let row = "{\"task_id\":\"\(task)\",\"outcome\":\(outcome)}"
            return try JSONDecoder().decode(KshiftTaskPrediction.self, from: Data(row.utf8)).outcome
        }
        let predicted = try decode(#"{"kind":"calculated","earliest_finish":"2026-12-04","predicted_delay_days":2,"basis":{"kind":"as_of_date"}}"#)
        XCTAssertEqual(predicted.label, "预计延期 2 天")
        XCTAssertNotEqual(predicted.accessibilityLabel, "延期 2 天")
        let noDelay = try decode(#"{"kind":"calculated","earliest_finish":"2026-12-04","predicted_delay_days":0,"basis":{"kind":"current_start"}}"#)
        XCTAssertEqual(noDelay.accessibilityLabel, "预计不延期")
        let unknown = try decode("{\"kind\":\"unknown\",\"reason\":\"missing_completion\",\"task_id\":\"\(task)\"}")
        XCTAssertEqual(unknown.label, "预计延期未知")
        XCTAssertEqual(unknown.accessibilityLabel, "预计延期未知：前置任务缺少真实完成时间")
        XCTAssertNil(try decode(#"{"kind":"not_applicable"}"#).label)
    }
}
