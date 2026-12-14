import Foundation
import KshiftCore
import KshiftPresentation
import XCTest

@testable import KshiftUI

@MainActor
final class WorkTimelineProjectionTests: XCTestCase {
    func testTimelineGeometryMatchesLegacyForBoundaryCases() {
        let timeZone = TimeZone(identifier: "UTC")!
        let projectToday = date("2026-03-10", in: timeZone)
        let items = [
            timelineItem("no-dates", start: nil, due: nil, position: 0),
            timelineItem("one-day", start: nil, due: "2026-03-10", position: 1),
            timelineItem("multi-day", start: "2026-03-09", due: "2026-03-12", position: 2),
            timelineItem("invalid-range", start: "2026-03-14", due: "2026-03-11", position: 3),
            timelineItem("clamped-range", start: "2026-01-01", due: "2026-06-01", position: 4),
        ]
        let rows = makeRows(items)

        let projection = WorkTimelineProjection(
            rows: rows,
            timeZone: timeZone,
            projectToday: projectToday,
            workItemToday: "2026-03-10"
        )
        let legacy = legacyTimelineGeometry(
            rows: rows,
            timeZone: timeZone,
            projectToday: projectToday,
            workItemToday: "2026-03-10"
        )

        assertTimeline(projection, matches: legacy)
        XCTAssertEqual(projection.dayCount, 91)
        XCTAssertEqual(projection.dayLabels.first, "3/3")
        XCTAssertEqual(projection.dayLabels.last, "6/1")
        XCTAssertEqual(projection.todayOffset, 7)
        XCTAssertEqual(projection.rows[0].id, items[0].id)
        XCTAssertNil(projection.rows[0].bar)
        XCTAssertEqual(projection.rows[1].bar?.label, "1d")
        XCTAssertEqual(projection.rows[2].bar?.label, "4d")
        XCTAssertEqual(projection.rows[3].bar?.label, "4d")
        XCTAssertEqual(projection.rows[4].bar?.label, "91d")
    }

    func testTimelineGeometryMatchesLegacyAcrossTimeZonesAndDST() {
        let scenarios: [(String, String, String, String, Int)] = [
            ("America/Los_Angeles", "2026-03-08", "2026-03-07", "2026-03-09", 3),
            ("Asia/Shanghai", "2026-03-08", "2026-03-08", "2026-03-08", 2),
        ]

        for (identifier, today, start, due, expectedTodayOffset) in scenarios {
            let timeZone = TimeZone(identifier: identifier)!
            let projectToday = date(today, in: timeZone)
            let rows = makeRows([
                timelineItem("spanning", start: start, due: due, position: 0),
                timelineItem("same-day", start: nil, due: today, position: 1),
            ])
            let projection = WorkTimelineProjection(
                rows: rows,
                timeZone: timeZone,
                projectToday: projectToday,
                workItemToday: today
            )
            let legacy = legacyTimelineGeometry(
                rows: rows,
                timeZone: timeZone,
                projectToday: projectToday,
                workItemToday: today
            )

            assertTimeline(projection, matches: legacy)
            XCTAssertEqual(projection.dayLabels.count, projection.dayCount)
            XCTAssertEqual(projection.todayOffset, expectedTodayOffset)
        }
    }

    func testSessionCachedProjectionMatchesLegacyGeometry() async throws {
        let timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = date("2026-03-08", in: timeZone)
        let context = try await makeSessionContext(items: boundaryItems(), now: now)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .hierarchy,
            sort: .manual,
            layout: .timeline
        )
        session.expandedItemIDs = []

        let rows = session.presentation.flatRows
        let projection = session.timelineProjection
        let legacy = legacyTimelineGeometry(
            rows: rows,
            timeZone: context.model.projectTimeZone,
            projectToday: context.model.projectToday,
            workItemToday: context.model.workItemToday
        )

        assertTimeline(projection, matches: legacy)
        XCTAssertEqual(session.timelineProjectionBuildCount, 1)
    }

    func testTimelineProjectionCacheInvalidationAndReadCounters() async throws {
        let timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = MutableNow(date("2026-03-08", in: timeZone))
        let context = try await makeSessionContext(items: boundaryItems(), nowBox: now)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .field,
            groupField: .status,
            sort: .manual,
            layout: .timeline
        )
        session.expandedItemIDs = []

        _ = session.timelineProjection
        XCTAssertEqual(session.timelineProjectionBuildCount, 1)
        let readsAfterBuild = session.timelineProjectionReadCount

        for _ in 0..<20 {
            _ = session.timelineProjection
        }
        XCTAssertEqual(session.timelineProjectionBuildCount, 1)
        XCTAssertEqual(
            session.timelineProjectionReadCount,
            readsAfterBuild + 20
        )

        let selected = session.presentation.flatRows[0].id
        session.select(selected)
        _ = session.timelineProjection
        XCTAssertEqual(session.timelineProjectionBuildCount, 1)

        session.query.layout = .board
        _ = session.timelineProjection
        XCTAssertEqual(session.timelineProjectionBuildCount, 1)

        assertRebuild(session, label: "filter") {
            session.query.filter.onlyNeedsReview = true
        }
        assertRebuild(session, label: "grouping mode") {
            session.query.groupingMode = .hierarchy
        }
        assertRebuild(session, label: "grouping field") {
            session.query.groupField = .assignee
        }
        assertRebuild(session, label: "sort") {
            session.query.sort = .title
        }
        assertRebuild(session, label: "expansion") {
            session.expandedItemIDs.insert(selected)
        }
        assertRebuild(session, label: "today") {
            now.value = date("2026-03-09", in: timeZone)
        }
        assertRebuild(session, label: "data revision") {
            context.model.externalWorkItems = Array(context.items.prefix(3))
        }
    }

    func testEnvironmentGatedTimelineProjectionBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_NAVIGATION_BENCHMARK"] == "1" else {
            throw XCTSkip("Set KSHIFT_NAVIGATION_BENCHMARK=1 to run the timeline benchmark")
        }

        let fixtureCount = 10_000
        let timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let projectToday = date("2026-03-08", in: timeZone)
        let items = benchmarkItems(count: fixtureCount, timeZone: timeZone)
        let context = try await makeSessionContext(
            items: items,
            nowBox: MutableNow(projectToday)
        )
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .field,
            groupField: .status,
            sort: .manual,
            layout: .timeline
        )
        session.expandedItemIDs = []

        let rows = session.presentation.flatRows
        let cached = session.timelineProjection
        let legacy = legacyTimelineGeometry(
            rows: rows,
            timeZone: context.model.projectTimeZone,
            projectToday: context.model.projectToday,
            workItemToday: context.model.workItemToday
        )
        assertTimeline(cached, matches: legacy)

        let warmups = 5
        let samples = 30
        var checksum: UInt64 = 0

        for _ in 0..<warmups {
            let geometry = legacyTimelineGeometry(
                rows: rows,
                timeZone: context.model.projectTimeZone,
                projectToday: context.model.projectToday,
                workItemToday: context.model.workItemToday
            )
            checksum &+= UInt64(geometry.dayCount)
        }
        for _ in 0..<warmups {
            let projection = session.timelineProjection
            checksum &+= UInt64(projection.dayCount)
        }

        var beforeSamples: [UInt64] = []
        var afterSamples: [UInt64] = []
        for _ in 0..<samples {
            let start = ContinuousClock.now
            let geometry = legacyTimelineGeometry(
                rows: rows,
                timeZone: context.model.projectTimeZone,
                projectToday: context.model.projectToday,
                workItemToday: context.model.workItemToday
            )
            let elapsed = start.duration(to: .now)
            checksum &+= UInt64(geometry.dayCount)
            beforeSamples.append(nanoseconds(elapsed))

            let cachedStart = ContinuousClock.now
            let projection = session.timelineProjection
            let cachedElapsed = cachedStart.duration(to: .now)
            checksum &+= UInt64(projection.dayCount)
            checksum &+= UInt64(projection.rows.count)
            checksum &+= UInt64(projection.dayLabels.count)
            checksum &+= UInt64(bitPattern: Int64(projection.todayOffset ?? 0))
            afterSamples.append(nanoseconds(cachedElapsed))
        }

        XCTAssertNotEqual(checksum, 0)
        let beforeP50 = percentile(beforeSamples, 0.50)
        let beforeP95 = percentile(beforeSamples, 0.95)
        let afterP50 = percentile(afterSamples, 0.50)
        let afterP95 = percentile(afterSamples, 0.95)
        let speedupP50 = Double(beforeP50) / Double(max(afterP50, 1))
        let speedupP95 = Double(beforeP95) / Double(max(afterP95, 1))

        print(
            "NAV_WORK_TIMELINE_NS fixture_items=\(fixtureCount) "
                + "timeline_rows=\(cached.rows.count) "
                + "before_p50_ns=\(beforeP50) before_p95_ns=\(beforeP95) "
                + "after_p50_ns=\(afterP50) after_p95_ns=\(afterP95) "
                + "speedup_p50=\(String(format: "%.2f", speedupP50)) "
                + "speedup_p95=\(String(format: "%.2f", speedupP95)) "
                + "timeline_builds=\(session.timelineProjectionBuildCount) "
                + "timeline_reads=\(session.timelineProjectionReadCount) "
                + "presentation_builds=\(session.presentationBuildCount) "
                + "projection_builds=\(session.projectionBuildCount)"
        )

        XCTAssertEqual(session.timelineProjectionBuildCount, 1)
        XCTAssertGreaterThan(speedupP50, 100)
        XCTAssertGreaterThan(speedupP95, 100)
    }

    private func assertRebuild(
        _ session: WorkListSession,
        label: String,
        mutation: () -> Void
    ) {
        let before = session.timelineProjectionBuildCount
        mutation()
        _ = session.timelineProjection
        XCTAssertEqual(
            session.timelineProjectionBuildCount,
            before + 1,
            "\(label) should invalidate the timeline projection exactly once"
        )
    }

    private func assertTimeline(
        _ projection: WorkTimelineProjection,
        matches legacy: LegacyTimelineGeometry,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(projection.rangeStart, legacy.rangeStart, file: file, line: line)
        XCTAssertEqual(projection.rangeEnd, legacy.rangeEnd, file: file, line: line)
        XCTAssertEqual(projection.dayCount, legacy.dayCount, file: file, line: line)
        XCTAssertEqual(projection.chartWidth, legacy.chartWidth, file: file, line: line)
        XCTAssertEqual(projection.dayLabels, legacy.dayLabels, file: file, line: line)
        XCTAssertEqual(projection.todayOffset, legacy.todayOffset, file: file, line: line)
        XCTAssertEqual(projection.rows.map(\.id), legacy.rowIDs, file: file, line: line)

        for row in projection.rows {
            let expected = legacy.bars[row.id]
            XCTAssertEqual(row.bar?.offset, expected?.offset, file: file, line: line)
            XCTAssertEqual(row.bar?.width, expected?.width, file: file, line: line)
            XCTAssertEqual(row.bar?.label, expected?.label, file: file, line: line)
        }
    }

    private func boundaryItems() -> [WorkItem] {
        [
            timelineItem("no-dates", start: nil, due: nil, position: 0),
            timelineItem("one-day", start: nil, due: "2026-03-08", position: 1),
            timelineItem("dst-span", start: "2026-03-07", due: "2026-03-09", position: 2),
            timelineItem("invalid", start: "2026-03-12", due: "2026-03-10", position: 3),
            timelineItem("clamped", start: "2025-12-01", due: "2026-04-30", position: 4),
        ]
    }

    private func benchmarkItems(count: Int, timeZone: TimeZone) -> [WorkItem] {
        let calendarStart = date("2026-01-01", in: timeZone)
        return (0..<count).map { index in
            let dueOffset = index % 365
            let due = isoString(calendarStart, addingDays: dueOffset, in: timeZone)
            let start: String?
            if index.isMultiple(of: 97) {
                start = nil
            } else {
                start = isoString(
                    calendarStart,
                    addingDays: dueOffset - (index % 7),
                    in: timeZone
                )
            }
            return timelineItem(
                "benchmark-\(index)",
                start: start,
                due: due,
                position: Int64(index)
            )
        }
    }

    private func timelineItem(
        _ objectID: String,
        start: String?,
        due: String?,
        position: Int64
    ) -> WorkItem {
        WorkItem(
            id: WorkItemID(
                projectID: sessionProjectID,
                provider: .github,
                kind: .issue,
                objectID: objectID
            ),
            kind: .issue,
            title: objectID,
            status: WorkItemStatus.allCases[Int(position) % WorkItemStatus.allCases.count],
            priority: .medium,
            startDate: start,
            dueDate: due,
            position: position,
            source: WorkItemSource(
                provider: .github,
                displayName: "wyz541/Kshift",
                objectID: objectID,
                externalObjectID: objectID,
                sourceVersion: "v1",
                freshness: .fresh
            )
        )
    }

    private func makeRows(_ items: [WorkItem]) -> [WorkItemRow] {
        items.enumerated().map { index, item in
            WorkItemRow(
                item: item,
                depth: index.isMultiple(of: 2) ? 0 : 1,
                hasChildren: false,
                isExpanded: false
            )
        }
    }

    private func makeSessionContext(
        items: [WorkItem],
        now: Date
    ) async throws -> TimelineSessionContext {
        try await makeSessionContext(items: items, nowBox: MutableNow(now))
    }

    private func makeSessionContext(
        items: [WorkItem],
        nowBox: MutableNow
    ) async throws -> TimelineSessionContext {
        let suite = "WorkTimelineProjectionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let project = ProjectSummary(
            id: sessionProjectID,
            name: "Timeline Project",
            code: "TIMELINE",
            colorHex: "#0A84FF",
            timeZone: "America/Los_Angeles",
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        let snapshot = ProjectSnapshot(
            project: project,
            people: Fixture.people,
            tasks: [],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [project],
            snapshots: [project.id: snapshot]
        )
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { nowBox.value }
        )
        await model.bootstrap()
        model.externalWorkItems = items
        model.externalWorkItemHierarchyLinks = []
        model.externalWorkItemLinks = []
        let session = WorkListSession(
            model: model,
            preferencesStore: WorkListPreferencesStore(
                defaults: defaults,
                keyPrefix: "test.work-list"
            )
        )
        session.synchronizeWithProject()
        return TimelineSessionContext(
            suite: suite,
            defaults: defaults,
            model: model,
            session: session,
            items: items
        )
    }

    private func legacyTimelineGeometry(
        rows: [WorkItemRow],
        timeZone: TimeZone,
        projectToday: Date,
        workItemToday: String,
        dayWidth: CGFloat = 30
    ) -> LegacyTimelineGeometry {
        let itemDates = rows.flatMap { row -> [Date] in
            [
                WorkListDate.date(from: row.item.startDate, timeZone: timeZone),
                WorkListDate.date(from: row.item.dueDate, timeZone: timeZone),
            ].compactMap { $0 }
        }
        let allDates = itemDates + [projectToday]
        let minDate = allDates.min() ?? projectToday
        let proposedStart = WorkListDate.addingDays(-2, to: minDate, timeZone: timeZone)
        let rangeEndWithoutClamp = allDates.max() ?? WorkListDate.addingDays(
            21,
            to: projectToday,
            timeZone: timeZone
        )
        let maxStart = WorkListDate.addingDays(
            -90,
            to: rangeEndWithoutClamp,
            timeZone: timeZone
        )
        let rangeStart = max(proposedStart, maxStart)
        let proposedEnd = WorkListDate.addingDays(
            2,
            to: rangeEndWithoutClamp,
            timeZone: timeZone
        )
        let maxEnd = WorkListDate.addingDays(90, to: rangeStart, timeZone: timeZone)
        let rangeEnd = min(proposedEnd, maxEnd)
        let dayCount = max(
            WorkListDate.daysBetween(rangeStart, and: rangeEnd, timeZone: timeZone) + 1,
            1
        )

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let dayLabels = (0..<dayCount).map { offset in
            let date = WorkListDate.addingDays(offset, to: rangeStart, timeZone: timeZone)
            let day = calendar.component(.day, from: date)
            let month = calendar.component(.month, from: date)
            return "\(month)/\(day)"
        }
        let todayOffset = WorkListDate.date(from: workItemToday, timeZone: timeZone).map {
            WorkListDate.daysBetween(rangeStart, and: $0, timeZone: timeZone)
        }
        var bars: [WorkItemID: LegacyBarGeometry] = [:]
        for row in rows {
            let item = row.item
            guard let start = WorkListDate.date(
                from: item.startDate ?? item.dueDate,
                timeZone: timeZone
            ), let due = WorkListDate.date(from: item.dueDate, timeZone: timeZone) else {
                continue
            }
            let startOffset = max(
                WorkListDate.daysBetween(rangeStart, and: min(start, due), timeZone: timeZone),
                0
            )
            let endOffset = min(
                WorkListDate.daysBetween(rangeStart, and: max(start, due), timeZone: timeZone),
                dayCount - 1
            )
            let width = max(CGFloat(endOffset - startOffset + 1) * dayWidth - 5, 24)
            let label = startOffset == endOffset ? "1d" : "\(endOffset - startOffset + 1)d"
            bars[row.id] = LegacyBarGeometry(
                offset: CGFloat(startOffset) * dayWidth + 3,
                width: width,
                label: label
            )
        }

        return LegacyTimelineGeometry(
            rowIDs: rows.map(\.id),
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            dayCount: dayCount,
            chartWidth: CGFloat(dayCount) * dayWidth,
            dayLabels: dayLabels,
            todayOffset: todayOffset,
            bars: bars
        )
    }

    private func date(_ iso: String, in timeZone: TimeZone) -> Date {
        WorkListDate.date(from: iso, timeZone: timeZone)!
    }

    private func isoString(_ date: Date, addingDays days: Int, in timeZone: TimeZone) -> String {
        WorkListDate.iso(
            from: WorkListDate.addingDays(days, to: date, timeZone: timeZone),
            timeZone: timeZone
        )
    }

    private func nanoseconds(_ duration: Duration) -> UInt64 {
        let components = duration.components
        let seconds = max(components.seconds, 0)
        let attoseconds = max(components.attoseconds, 0)
        return UInt64(seconds) * 1_000_000_000
            + UInt64(attoseconds / 1_000_000_000)
    }

    private func percentile(_ samples: [UInt64], _ percentile: Double) -> UInt64 {
        let sorted = samples.sorted()
        let index = Int(ceil(percentile * Double(sorted.count))) - 1
        return sorted[min(max(index, 0), sorted.count - 1)]
    }

    private let sessionProjectID = "timeline-project"
}

private struct LegacyBarGeometry: Equatable {
    let offset: CGFloat
    let width: CGFloat
    let label: String
}

private struct LegacyTimelineGeometry {
    let rowIDs: [WorkItemID]
    let rangeStart: Date
    let rangeEnd: Date
    let dayCount: Int
    let chartWidth: CGFloat
    let dayLabels: [String]
    let todayOffset: Int?
    let bars: [WorkItemID: LegacyBarGeometry]
}

private final class MutableNow: @unchecked Sendable {
    var value: Date

    init(_ value: Date) {
        self.value = value
    }
}

private struct TimelineSessionContext {
    let suite: String
    let defaults: UserDefaults
    let model: AppModel
    let session: WorkListSession
    let items: [WorkItem]

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
    }
}
