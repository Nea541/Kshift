import XCTest
@testable import KshiftCore
@testable import KshiftUI
import KshiftPresentation

@MainActor
final class PeopleScheduleTests: XCTestCase {
    private let fixtureDate = "2026-11-13"

    func testPeopleScheduleIsDefaultWithoutSavedViewMode() async throws {
        let context = try makeContext()
        defer { context.cleanup() }

        let model = context.model()
        XCTAssertEqual(model.viewMode, .peopleSchedule)

        await model.bootstrap()

        XCTAssertEqual(model.viewMode, .peopleSchedule)
        XCTAssertEqual(model.schedulePeriod, .week)
        XCTAssertEqual(model.schedulePresentation, .timeline)
        XCTAssertEqual(model.scheduleDensity, .compact)
        XCTAssertEqual(model.schedulePeopleColumnWidth, 196)
        XCTAssertEqual(model.scheduleDateColumnWidth, 96)
    }

    func testExplicitViewModeIsRestoredPerProject() async throws {
        let context = try makeContext()
        defer { context.cleanup() }

        let first = context.model()
        await first.bootstrap()
        first.viewMode = .board

        let restored = context.model()
        await restored.bootstrap()
        XCTAssertEqual(restored.viewMode, .board)

        await restored.selectProject(Fixture.customer.id)
        XCTAssertEqual(restored.viewMode, .peopleSchedule)
    }

    func testScheduleStateIsRestoredPerProject() async throws {
        let context = try makeContext()
        defer { context.cleanup() }

        let first = context.model()
        await first.bootstrap()
        first.schedulePeriod = .month
        first.schedulePresentation = .matrix
        first.scheduleDensity = .comfortable
        first.setSchedulePeopleColumnWidth(240)
        first.setScheduleDateColumnWidth(320)
        first.selectDate(try XCTUnwrap(FixtureDate.date(from: "2026-11-18", calendar: first.projectCalendar)))
        first.setScheduleScrollAnchor(try XCTUnwrap(FixtureDate.date(from: "2026-11-20", calendar: first.projectCalendar)))
        first.toggleSchedulePersonCollapsed("person-noah")

        let restored = context.model()
        await restored.bootstrap()

        XCTAssertEqual(restored.schedulePeriod, .month)
        XCTAssertEqual(restored.schedulePresentation, .matrix)
        XCTAssertEqual(restored.scheduleDensity, .comfortable)
        XCTAssertEqual(restored.schedulePeopleColumnWidth, 240)
        XCTAssertEqual(restored.scheduleDateColumnWidth, 320)
        XCTAssertEqual(restored.selectedDateString, "2026-11-18")
        XCTAssertEqual(restored.scheduleScrollAnchorDayID, "2026-11-20")
        XCTAssertTrue(restored.collapsedSchedulePersonIDs.contains("person-noah"))
    }

    func testLegacyPreferencesDefaultToTimelinePresentation() throws {
        let decoded = try JSONDecoder().decode(
            PlannerViewPreferences.self,
            from: Data("{}".utf8)
        )
        XCTAssertEqual(decoded.schedulePresentation, .timeline)
    }

    func testLegacyMonthPeriodPreferencesStillDefaultToTimeline() throws {
        let decoded = try JSONDecoder().decode(
            PlannerViewPreferences.self,
            from: Data(#"{"schedulePeriod":"month"}"#.utf8)
        )
        XCTAssertEqual(decoded.schedulePresentation, .timeline)
        XCTAssertEqual(decoded.schedulePeriod, .month)
    }

    func testCalendarPresentationRangeAndNavigationSteps() async throws {
        let context = try makeContext()
        defer { context.cleanup() }
        let model = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { FixtureDate.date(from: self.fixtureDate, calendar: self.projectCalendar) ?? .now },
            scheduleFirstWeekday: 2,
            preferencesStore: PlannerViewPreferencesStore(defaults: context.defaults)
        )
        await model.bootstrap()
        let calendar = model.projectCalendar
        let fixtureDay = try XCTUnwrap(FixtureDate.date(from: fixtureDate, calendar: calendar))

        func resetAndSelect(_ presentation: PeopleSchedulePresentation) {
            model.selectDate(fixtureDay)
            model.setSchedulePresentation(presentation)
        }
        func iso(_ date: Date) -> String {
            KshiftDate.isoString(from: date, calendar: calendar)
        }

        resetAndSelect(.day)
        XCTAssertEqual(model.scheduleDays.count, 1)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-13")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-11-13")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-11-14")

        resetAndSelect(.week)
        XCTAssertEqual(model.scheduleDays.count, 7)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-09")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-11-15")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-11-20")
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-16")

        resetAndSelect(.month)
        XCTAssertEqual(model.scheduleDays.count, 30)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-01")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-11-30")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-12-13")
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-12-01")

        resetAndSelect(.agenda)
        XCTAssertEqual(model.scheduleDays.count, 30)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-01")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-12-13")

        resetAndSelect(.year)
        XCTAssertEqual(model.scheduleDays.count, 365)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-01-01")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-12-31")
        XCTAssertTrue(model.scheduleRangeTitle.contains("2026"))
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2027-11-13")
        XCTAssertEqual(iso(model.scheduleRangeStart), "2027-01-01")

        resetAndSelect(.multiDay)
        XCTAssertEqual(model.scheduleDays.count, 3)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-13")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-11-15")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-11-16")
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-16")

        resetAndSelect(.multiWeek)
        XCTAssertEqual(model.scheduleDays.count, 28)
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-11-09")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2026-12-06")
        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.selectedDateString, "2026-12-11")
        XCTAssertEqual(iso(model.scheduleRangeStart), "2026-12-07")
        XCTAssertEqual(iso(model.scheduleRangeEnd), "2027-01-03")

        model.selectDate(fixtureDay)
        model.openScheduleMonth(fixtureDay)
        XCTAssertEqual(model.schedulePresentation, .month)
        XCTAssertEqual(model.selectedDateString, fixtureDate)
        model.openScheduleDay(fixtureDay)
        XCTAssertEqual(model.schedulePresentation, .day)
        XCTAssertEqual(model.selectedDateString, fixtureDate)
    }

    func testCalendarProjectionAggregatesSpanningTasksAndAgendaSections() throws {
        var calendar = projectCalendar
        calendar.firstWeekday = 2
        let days = makeDays(start: "2026-11-09", count: 7, calendar: calendar)
        let tasks = [
            task(id: "span", title: "Span", start: "2026-11-10", due: "2026-11-12"),
            task(id: "single", title: "Single", start: "2026-11-11", due: "2026-11-11"),
            task(id: "outside", title: "Outside", start: "2026-11-20", due: "2026-11-20"),
        ]

        let buckets = PeopleScheduleCalendarLayout.tasksByDay(
            for: tasks,
            days: days,
            calendar: calendar
        )
        XCTAssertEqual(buckets.map(\.count), [0, 1, 2, 1, 0, 0, 0])
        XCTAssertEqual(Set(buckets[1].map(\.id)), ["span"])
        XCTAssertEqual(Set(buckets[2].map(\.id)), ["span", "single"])
        XCTAssertEqual(Set(buckets[3].map(\.id)), ["span"])

        let agenda = PeopleScheduleCalendarLayout.agendaSections(
            for: tasks,
            days: days,
            calendar: calendar
        )
        XCTAssertEqual(agenda.map { KshiftDate.isoString(from: $0.date, calendar: calendar) }, [
            "2026-11-10", "2026-11-11", "2026-11-12",
        ])
        XCTAssertEqual(agenda.map(\.tasks.count), [1, 2, 1])

        let monthGrid = PeopleScheduleCalendarLayout.monthGridDays(
            for: try XCTUnwrap(KshiftDate.date(from: "2026-12-13", calendar: calendar)),
            calendar: calendar
        )
        XCTAssertEqual(monthGrid.count, 42)
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(monthGrid.first?.date), calendar: calendar),
            "2026-11-30"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: try XCTUnwrap(monthGrid.last?.date), calendar: calendar),
            "2027-01-10"
        )
        XCTAssertEqual(
            PeopleScheduleCalendarLayout.monthStarts(
                inYearContaining: try XCTUnwrap(KshiftDate.date(from: "2026-12-13", calendar: calendar)),
                calendar: calendar
            ).count,
            12
        )
        XCTAssertEqual(
            PeopleScheduleCalendarLayout.multiWeekDays(
                startingAt: try XCTUnwrap(KshiftDate.date(from: "2026-11-13", calendar: calendar)),
                calendar: calendar
            ).count,
            28
        )

        let preferredOrder = [
            task(id: "normal", title: "Normal", start: "2026-11-11", due: "2026-11-11", priority: .low),
            task(id: "urgent", title: "Urgent", start: "2026-11-11", due: "2026-11-11", priority: .urgent),
        ]
        let reordered = PeopleScheduleCalendarLayout.tasksByDay(
            for: preferredOrder,
            days: [try XCTUnwrap(KshiftDate.date(from: "2026-11-11", calendar: calendar))],
            calendar: calendar
        )
        XCTAssertEqual(reordered.first?.map(\.id), ["normal", "urgent"])
    }

    func testCalendarRangesKeepCivilDaysAcrossDST() async throws {
        let context = try makeContext()
        defer { context.cleanup() }
        let timeZone = "America/New_York"
        let project = ProjectSummary(
            id: Fixture.focus.id,
            name: "DST schedule",
            code: "DST",
            colorHex: "#0A84FF",
            timeZone: timeZone,
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        let snapshot = ProjectSnapshot(
            project: project,
            people: Fixture.people,
            tasks: [],
            audit: []
        )
        let model = AppModel(
            client: FakeKshiftClient(
                projects: [project],
                snapshots: [project.id: snapshot]
            ),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { FixtureDate.date(from: "2026-03-08", calendar: self.projectCalendar) ?? .now },
            scheduleFirstWeekday: 2,
            preferencesStore: PlannerViewPreferencesStore(defaults: context.defaults)
        )
        await model.bootstrap()
        let calendar = model.projectCalendar
        let springForward = try XCTUnwrap(
            KshiftDate.date(from: "2026-03-08", calendar: calendar)
        )
        model.selectDate(springForward)
        model.setSchedulePresentation(.multiDay)

        XCTAssertEqual(
            model.scheduleDays.map { KshiftDate.isoString(from: $0, calendar: calendar) },
            ["2026-03-08", "2026-03-09", "2026-03-10"]
        )
        XCTAssertTrue(model.scheduleDays.allSatisfy { $0 == calendar.startOfDay(for: $0) })

        model.setSchedulePresentation(.month)
        XCTAssertEqual(model.scheduleDays.count, 31)
        let ids = model.scheduleDays.map { KshiftDate.isoString(from: $0, calendar: calendar) }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.first, "2026-03-01")
        XCTAssertEqual(ids.last, "2026-03-31")
    }

    func testCalendarPresentationPersistsPerProject() async throws {
        let context = try makeContext()
        defer { context.cleanup() }

        let first = context.model()
        await first.bootstrap()
        first.schedulePresentation = .multiWeek

        let restored = context.model()
        await restored.bootstrap()
        XCTAssertEqual(restored.schedulePresentation, .multiWeek)

        await restored.selectProject(Fixture.customer.id)
        XCTAssertEqual(restored.schedulePresentation, .timeline)
    }

    func testCalendarVisibleTaskLimitAndColumnMetricsTrackDensity() {
        XCTAssertEqual(ScheduleCalendarMetrics.visibleTaskLimit(for: .compact), 2)
        XCTAssertEqual(ScheduleCalendarMetrics.visibleTaskLimit(for: .standard), 2)
        XCTAssertEqual(ScheduleCalendarMetrics.visibleTaskLimit(for: .comfortable), 3)
        XCTAssertEqual(
            ScheduleCalendarMetrics.dayColumnMinimumWidth(for: .week, accessibility: false),
            868
        )
        XCTAssertEqual(
            ScheduleCalendarMetrics.dayColumnMinimumWidth(for: .week, accessibility: true),
            1_120
        )
        XCTAssertEqual(ScheduleCalendarMetrics.monthCellHeight(accessibility: false), 104)
        XCTAssertEqual(ScheduleCalendarMetrics.monthCellHeight(accessibility: true), 148)
    }

    func testRegularTimelineTaskBarUsesDayAlignedRoundedGeometry() {
        XCTAssertEqual(ScheduleTaskMetrics.cornerRadius, 10)
        XCTAssertEqual(ScheduleTaskMetrics.visualHeight, 36)
        XCTAssertEqual(ScheduleTaskMetrics.hitHeight, 44)
        XCTAssertEqual(ScheduleTaskMetrics.statusFrame, 22)
        XCTAssertEqual(ScheduleTaskMetrics.lightTintOpacity, 0.14, accuracy: 0.0001)
        XCTAssertEqual(ScheduleTaskMetrics.darkTintOpacity, 0.24, accuracy: 0.0001)
        XCTAssertEqual(
            ScheduleTaskMetrics.dayDividerOffsets(dayCount: 4, dateWidth: 96),
            [88, 184, 280]
        )
        XCTAssertTrue(
            ScheduleTaskMetrics.displaysSpanLabel(taskWidth: 220, dayCount: 4)
        )
        XCTAssertFalse(
            ScheduleTaskMetrics.displaysSpanLabel(taskWidth: 320, dayCount: 1)
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.trailingReservation(showSpanLabel: true),
            42
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.trailingReservation(showSpanLabel: false),
            10
        )
    }

    func testMacPointerDensityIsCompactWithoutReducingTouchTargets() {
        XCTAssertEqual(
            ScheduleTaskMetrics.lanePitch(density: .compact, macOSPointer: true),
            32
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.visualHeight(for: .compact, macOSPointer: true),
            26
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.hitHeight(for: .compact, macOSPointer: true),
            32
        )
        XCTAssertEqual(ScheduleTaskMetrics.taskCornerRadius(macOSPointer: true), 8)
        XCTAssertEqual(ScheduleTaskMetrics.horizontalInset(macOSPointer: true), 6)
        XCTAssertEqual(ScheduleTaskMetrics.statusSize(macOSPointer: true), 18)
        XCTAssertEqual(ScheduleTaskMetrics.statusGlyphSize(macOSPointer: true), 12)
        XCTAssertLessThan(
            ScheduleTaskMetrics.statusGlyphSize(macOSPointer: true),
            ScheduleTaskMetrics.statusSize(macOSPointer: true)
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.rowHeight(
                laneCount: 1,
                laneHeight: 32,
                macOSPointer: true
            ),
            36
        )

        XCTAssertEqual(
            ScheduleTaskMetrics.lanePitch(density: .compact, macOSPointer: false),
            40
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.visualHeight(for: .compact, macOSPointer: false),
            36
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.hitHeight(for: .compact, macOSPointer: false),
            44
        )
        XCTAssertEqual(ScheduleTaskMetrics.taskCornerRadius(macOSPointer: false), 10)
        XCTAssertEqual(ScheduleTaskMetrics.horizontalInset(macOSPointer: false), 8)
        XCTAssertEqual(ScheduleTaskMetrics.statusSize(macOSPointer: false), 22)
        XCTAssertEqual(ScheduleTaskMetrics.statusGlyphSize(macOSPointer: false), 15)
        XCTAssertLessThan(
            ScheduleTaskMetrics.statusGlyphSize(macOSPointer: false),
            ScheduleTaskMetrics.statusSize(macOSPointer: false)
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.rowHeight(
                laneCount: 1,
                laneHeight: 40,
                macOSPointer: false
            ),
            56
        )
    }

    func testTaskStatusSymbolsStayInCircleFamily() {
        XCTAssertEqual(TaskStatus.todo.symbol, "circle")
        XCTAssertEqual(TaskStatus.inProgress.symbol, "circle.lefthalf.filled")
        XCTAssertEqual(TaskStatus.blocked.symbol, "exclamationmark.circle.fill")
        XCTAssertEqual(TaskStatus.done.symbol, "checkmark.circle.fill")
    }

    func testMacCompactDensityShowsAtLeastTwentyFivePercentMoreLanes() {
        let availableHeight: CGFloat = 640
        let previousLaneCount = Int(availableHeight / 40)
        let compactLaneCount = Int(
            availableHeight / ScheduleTaskMetrics.lanePitch(
                density: .compact,
                macOSPointer: true
            )
        )

        XCTAssertGreaterThanOrEqual(
            Double(compactLaneCount) / Double(previousLaneCount),
            1.25
        )
        XCTAssertGreaterThanOrEqual(
            Int(560 / ScheduleTaskMetrics.rowHeight(
                laneCount: 1,
                laneHeight: 32,
                macOSPointer: true
            )),
            Int(Double(Int(560 / 56)) * 1.25)
        )
    }

    func testScheduleMatrixMetricsCompactRowsAndOverflowAccess() {
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .compact,
                macOSPointer: true,
                typeScale: 1
            ),
            48
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .standard,
                macOSPointer: true,
                typeScale: 1
            ),
            60
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .comfortable,
                macOSPointer: true,
                typeScale: 1
            ),
            84
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .compact,
                macOSPointer: false,
                typeScale: 1
            ),
            56
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .standard,
                macOSPointer: false,
                typeScale: 1
            ),
            64
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixRowHeight(
                density: .compact,
                macOSPointer: true,
                typeScale: 1.68
            ),
            80.64,
            accuracy: 0.001
        )

        XCTAssertEqual(
            ScheduleTaskMetrics.matrixTaskRowHeight(
                density: .compact,
                macOSPointer: true,
                typeScale: 1
            ),
            20
        )
        XCTAssertEqual(ScheduleTaskMetrics.matrixCellSpacing(density: .compact), 2)
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixCellVerticalPadding(
                density: .compact,
                macOSPointer: true
            ),
            3
        )
        XCTAssertEqual(
            ScheduleTaskMetrics.matrixCellVerticalPadding(
                density: .compact,
                macOSPointer: false
            ),
            4
        )
        XCTAssertEqual(ScheduleTaskMetrics.matrixVisibleTaskLimit(density: .compact), 2)
        XCTAssertEqual(ScheduleTaskMetrics.matrixVisibleTaskLimit(density: .standard), 2)
        XCTAssertEqual(ScheduleTaskMetrics.matrixVisibleTaskLimit(density: .comfortable), 3)

        let compactCellHeight = 2 * 20 + 2 + 2 * 3
        let standardCellHeight = 2 * 20 + 3 + 2 * 4
        let comfortableCellHeight = 3 * 22 + 2 * 3 + 2 * 5
        XCTAssertLessThanOrEqual(compactCellHeight, 48)
        XCTAssertLessThanOrEqual(standardCellHeight, 60)
        XCTAssertLessThanOrEqual(comfortableCellHeight, 84)

        let availableHeight: CGFloat = 640
        let baselineRowCount = Int(availableHeight / 84)
        let compactRowCount = Int(
            availableHeight / ScheduleTaskMetrics.matrixRowHeight(
                density: .compact,
                macOSPointer: true,
                typeScale: 1
            )
        )
        XCTAssertGreaterThanOrEqual(
            Double(compactRowCount) / Double(baselineRowCount),
            1.25
        )

        let matrixTasks = (1...4).map { index in
            task(
                id: "task-matrix-\(index)",
                title: "Matrix task \(index)",
                start: "2026-11-13",
                due: "2026-11-13"
            )
        }
        let compactPartition = ScheduleTaskMetrics.matrixTaskPartition(
            matrixTasks,
            density: .compact
        )
        XCTAssertEqual(
            compactPartition.visible.map(\.id),
            ["task-matrix-1", "task-matrix-2"]
        )
        XCTAssertEqual(
            compactPartition.overflow.map(\.id),
            ["task-matrix-3", "task-matrix-4"]
        )

        let comfortablePartition = ScheduleTaskMetrics.matrixTaskPartition(
            matrixTasks,
            density: .comfortable
        )
        XCTAssertEqual(
            comfortablePartition.visible.map(\.id),
            ["task-matrix-1", "task-matrix-2", "task-matrix-3"]
        )
        XCTAssertEqual(
            comfortablePartition.overflow.map(\.id),
            ["task-matrix-4"]
        )
    }

    func testDistinctMatrixTasksIncludeEachIntersectingDayOnce() {
        let calendar = projectCalendar
        let days = makeDays(start: "2026-11-13", count: 3, calendar: calendar)
        let spanning = task(
            id: "task-matrix-span",
            title: "Spanning task",
            start: "2026-11-13",
            due: "2026-11-14"
        )
        let second = task(
            id: "task-matrix-second",
            title: "Second task",
            start: "2026-11-14",
            due: "2026-11-14"
        )
        let slices = PeopleScheduleLayout.slices(
            for: [spanning, second],
            days: days,
            calendar: calendar
        )

        XCTAssertEqual(
            PeopleScheduleLayout.distinctTasks(on: 0, in: slices).map(\.id),
            ["task-matrix-span"]
        )
        XCTAssertEqual(
            Set(PeopleScheduleLayout.distinctTasks(on: 1, in: slices).map(\.id)),
            Set(["task-matrix-span", "task-matrix-second"])
        )
        XCTAssertTrue(PeopleScheduleLayout.distinctTasks(on: 2, in: slices).isEmpty)
    }

    func testScheduleColumnWidthsClampToSpecifiedBounds() async throws {
        let context = try makeContext()
        defer { context.cleanup() }

        let model = context.model()
        await model.bootstrap()
        model.setScheduleDateColumnWidth(1)
        XCTAssertEqual(model.scheduleDateColumnWidth, 96)
        model.setScheduleDateColumnWidth(999)
        XCTAssertEqual(model.scheduleDateColumnWidth, 360)
        model.setSchedulePeopleColumnWidth(1)
        XCTAssertEqual(model.schedulePeopleColumnWidth, 168)
        model.setSchedulePeopleColumnWidth(999)
        XCTAssertEqual(model.schedulePeopleColumnWidth, 320)
    }

    func testWeekMonthAndPeriodNavigationUseProjectCalendar() async throws {
        let context = try makeContext()
        defer { context.cleanup() }
        let model = context.model()
        await model.bootstrap()
        model.selectDate(try XCTUnwrap(FixtureDate.date(from: fixtureDate, calendar: model.projectCalendar)))

        XCTAssertEqual(model.scheduleDays.count, 7)
        model.setSchedulePeriod(.month)
        XCTAssertEqual(model.scheduleDays.count, 30)
        XCTAssertEqual(model.projectCalendar.component(.month, from: model.scheduleRangeStart), 11)

        model.moveSchedulePeriod(1)
        XCTAssertEqual(model.scheduleDays.count, 31)
        XCTAssertEqual(model.projectCalendar.component(.month, from: model.scheduleRangeStart), 12)
    }

    func testScheduleWeekMatchesSharedWindowsFixture() async throws {
        struct WeekFixture: Decodable {
            struct Span: Decodable {
                let id: String
                let start: String
                let end: String
            }
            struct Case: Decodable {
                let firstWeekday: String
                let timeZone: String
                let now: Date
                let selected: String
                let previous: [String]
                let current: [String]
                let next: [String]
                let visibleTasks: [[String]]
                let visibleSpans: [[String: [Int]]]?
            }
            let tasks: [Span]
            let cases: [Case]
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "crates/kshift-windows/fixtures/schedule-week-parity.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let fixture = try decoder.decode(WeekFixture.self, from: Data(contentsOf: url))
        for item in fixture.cases {
            let context = try makeContext()
            defer { context.cleanup() }
            let project = ProjectSummary(
                id: Fixture.focus.id, name: "Week parity", code: "WEEK", colorHex: "#0A84FF",
                timeZone: item.timeZone, memberIDs: Fixture.people.map(\.id), revision: 25
            )
            let tasks = fixture.tasks.map { task(id: $0.id, title: $0.id, start: $0.start, due: $0.end) }
            let snapshot = ProjectSnapshot(project: project, people: Fixture.people, tasks: tasks, audit: [])
            let firstWeekday = try XCTUnwrap(["sun": 1, "mon": 2][item.firstWeekday])
            let model = AppModel(
                client: FakeKshiftClient(projects: [project], snapshots: [project.id: snapshot]),
                platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                now: { item.now },
                scheduleFirstWeekday: firstWeekday,
                preferencesStore: PlannerViewPreferencesStore(defaults: context.defaults)
            )
            await model.bootstrap()
            model.selectScheduleToday()
            XCTAssertEqual(model.projectTimeZone.identifier, item.timeZone)
            XCTAssertEqual(model.selectedDateString, item.selected)
            let calendar = model.scheduleCalendar
            let weekday = calendar.component(.weekday, from: model.selectedDate)
            let label = "\(item.timeZone) / \(item.selected)"
            let ranges = [item.previous, item.current, item.next]
            var weekStarts: [Date] = []
            for (index, expected) in ranges.enumerated() {
                model.moveSchedulePeriod(index == 0 ? -1 : 1)
                let days = model.scheduleDays
                let spans = PeopleScheduleLayout.slices(for: model.tasks, days: days, calendar: calendar)
                XCTAssertEqual(spans.map(\.task.id).sorted(), item.visibleTasks[index], label)
                if let expectedSpans = item.visibleSpans {
                    let bounds = Dictionary(uniqueKeysWithValues: spans.map { ($0.task.id, [$0.startIndex, $0.endIndex]) })
                    XCTAssertEqual(bounds, expectedSpans[index], label)
                }
                XCTAssertEqual(days.count, 7, label)
                XCTAssertTrue(days.contains(model.selectedDate), label)
                XCTAssertTrue(days.allSatisfy { $0 == calendar.startOfDay(for: $0) }, label)
                XCTAssertEqual(calendar.component(.weekday, from: model.selectedDate), weekday, label)
                XCTAssertEqual(days.first, model.scheduleRangeStart, label)
                XCTAssertEqual(days.last, model.scheduleRangeEnd, label)
                XCTAssertEqual(
                    [model.scheduleRangeStart, model.scheduleRangeEnd].map {
                        KshiftDate.isoString(from: $0, calendar: calendar)
                    },
                    expected, label
                )
                weekStarts.append(model.scheduleRangeStart)
            }
            let buckets = PeopleScheduleLayout.weekBuckets(for: model.tasks, alwaysInclude: weekStarts, calendar: calendar)
            for (index, start) in weekStarts.enumerated() {
                let matches = buckets.filter { calendar.isDate($0.start, inSameDayAs: start) }
                XCTAssertEqual(matches.map(\.start), [start], label)
                XCTAssertEqual(matches.map(\.taskCount), [item.visibleTasks[index].count], label)
                let end = try XCTUnwrap(matches.first?.end)
                XCTAssertEqual(KshiftDate.isoString(from: end, calendar: calendar), ranges[index][1], label)
                XCTAssertEqual(end, calendar.startOfDay(for: end), label)
            }
            model.selectScheduleToday()
            XCTAssertEqual(model.selectedDateString, item.selected)
        }
    }

    func testLaneAllocationReusesTracksAndKeepsOverlapsSeparate() throws {
        let calendar = projectCalendar
        let days = makeDays(start: "2026-11-01", count: 10, calendar: calendar)
        let tasks = [
            task(id: "a", title: "A", start: "2026-11-01", due: "2026-11-03"),
            task(id: "b", title: "B", start: "2026-11-02", due: "2026-11-02", priority: .high),
            task(id: "c", title: "C", start: "2026-11-04", due: "2026-11-04", priority: .low),
        ]

        let slices = PeopleScheduleLayout.slices(for: tasks, days: days, calendar: calendar)
        let lanes = Dictionary(uniqueKeysWithValues: slices.map { ($0.task.id, $0.lane) })

        XCTAssertEqual(lanes["a"], 0)
        XCTAssertEqual(lanes["b"], 1)
        XCTAssertEqual(lanes["c"], 0)
        XCTAssertEqual(PeopleScheduleLayout.laneCount(for: slices), 2)
    }

    func testWeekBucketsCountCrossWeekTasksAndKeepIncludedEmptyWeeks() throws {
        var calendar = projectCalendar
        calendar.firstWeekday = 1
        let tasks = [
            task(id: "a", title: "A", start: "2026-11-03", due: "2026-11-03"),
            task(id: "b", title: "B", start: "2026-11-12", due: "2026-11-16"),
            task(id: "c", title: "C", start: "2026-11-17", due: "2026-11-17"),
        ]
        let alwaysInclude = [
            try XCTUnwrap(FixtureDate.date(from: "2026-11-18", calendar: calendar)),
            try XCTUnwrap(FixtureDate.date(from: "2026-11-25", calendar: calendar)),
        ]

        let buckets = PeopleScheduleLayout.weekBuckets(
            for: tasks,
            alwaysInclude: alwaysInclude,
            calendar: calendar
        )

        XCTAssertEqual(
            buckets.map { KshiftDate.isoString(from: $0.start, calendar: calendar) },
            ["2026-11-01", "2026-11-08", "2026-11-15", "2026-11-22"]
        )
        XCTAssertEqual(
            buckets.map { KshiftDate.isoString(from: $0.end, calendar: calendar) },
            ["2026-11-07", "2026-11-14", "2026-11-21", "2026-11-28"]
        )
        // "b" spans two weeks and counts in both; the 11/22 week has no tasks
        // and appears only because a date inside it is always included.
        XCTAssertEqual(buckets.map(\.taskCount), [1, 1, 2, 0])
    }

    func testPriorityAndStatusOrderingWithinSameStartDay() throws {
        let calendar = projectCalendar
        let days = makeDays(start: "2026-11-01", count: 4, calendar: calendar)
        let tasks = [
            task(id: "done", title: "Done", start: "2026-11-01", due: "2026-11-01", status: .done),
            task(id: "todo", title: "Todo", start: "2026-11-01", due: "2026-11-01", status: .todo),
            task(id: "blocked", title: "Blocked", start: "2026-11-01", due: "2026-11-01", status: .blocked),
            task(id: "urgent", title: "Urgent", start: "2026-11-01", due: "2026-11-01", priority: .urgent),
        ]

        let slices = PeopleScheduleLayout.slices(for: tasks, days: days, calendar: calendar)
        XCTAssertEqual(slices.map(\.task.id), ["urgent", "blocked", "todo", "done"])
    }

    func testClippedTitleWidthStaysInsideTaskBounds() {
        XCTAssertEqual(
            PeopleScheduleLayout.clippedTitleWidth(
                taskWidth: 90,
                leadingInset: 42
            ),
            40
        )
        XCTAssertEqual(
            PeopleScheduleLayout.clippedTitleWidth(
                taskWidth: 32,
                leadingInset: 42
            ),
            0
        )
    }

    func testStickyTitleMovesFromTaskStartToViewportEdge() {
        let fullyVisible = PeopleScheduleLayout.stickyTitleLeading(
            taskStartIndex: 2,
            dateColumnWidth: 120,
            taskWidth: 240,
            horizontalOffset: 100,
            viewportWidth: 700
        )
        let clippedLeft = PeopleScheduleLayout.stickyTitleLeading(
            taskStartIndex: 2,
            dateColumnWidth: 120,
            taskWidth: 480,
            horizontalOffset: 300,
            viewportWidth: 700
        )

        XCTAssertEqual(fullyVisible, 8)
        XCTAssertEqual(clippedLeft, 68)
    }

    func testHiddenSuccessorMarkersAreAtMostOnePerLaneAndMutuallyExclusive() throws {
        let calendar = projectCalendar
        let days = makeDays(start: "2026-11-01", count: 10, calendar: calendar)
        let slices = PeopleScheduleLayout.slices(
            for: [
                task(id: "later", title: "Later", start: "2026-11-08", due: "2026-11-08"),
            ],
            days: days,
            calendar: calendar
        )

        let hiddenMarkers = PeopleScheduleLayout.hiddenSuccessorMarkers(
            in: slices,
            visibleStartIndex: 0,
            visibleEndIndex: 2
        )
        XCTAssertEqual(hiddenMarkers[0]?.task.id, "later")

        let visibleSlices = PeopleScheduleLayout.slices(
            for: [
                task(id: "visible", title: "Visible", start: "2026-11-01", due: "2026-11-01"),
                task(id: "later", title: "Later", start: "2026-11-08", due: "2026-11-08"),
            ],
            days: days,
            calendar: calendar
        )
        let mutuallyExclusiveMarkers = PeopleScheduleLayout.hiddenSuccessorMarkers(
            in: visibleSlices,
            visibleStartIndex: 0,
            visibleEndIndex: 2
        )
        XCTAssertTrue(mutuallyExclusiveMarkers.isEmpty)
    }

    func testSearchMatchesDescriptionAndTagsAndTagFilterNarrowsResults() async throws {
        let calendar = projectCalendar
        let tagged = task(
            id: "tagged",
            title: "Release checklist",
            notes: "legal approval required",
            start: fixtureDate,
            due: fixtureDate,
            tags: ["launch", "approval"]
        )
        let snapshot = ProjectSnapshot(
            project: Fixture.focus,
            people: Fixture.people,
            tasks: [tagged],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus],
            snapshots: [Fixture.focus.id: snapshot]
        )
        let model = contextModel(client: client)

        await model.bootstrap()
        XCTAssertEqual(model.selectedDateString, fixtureDate)
        model.searchText = "legal"
        XCTAssertEqual(model.filteredTasks.map(\.id), ["tagged"])
        model.searchText = "launch"
        XCTAssertEqual(model.filteredTasks.map(\.id), ["tagged"])
        model.searchText = ""
        model.filter.tags = ["approval"]
        XCTAssertEqual(model.filteredTasks.map(\.id), ["tagged"])
        model.filter.tags = ["missing"]
        XCTAssertTrue(model.filteredTasks.isEmpty)
        XCTAssertEqual(calendar.timeZone.identifier, "Asia/Shanghai")
    }

    func testMoveScheduleTaskUpdatesAssigneeAndPreservesDuration() async throws {
        let calendar = projectCalendar
        let taskValue = task(
            id: "multi-day",
            title: "Multi-day",
            start: "2026-11-13",
            due: "2026-11-15"
        )
        let snapshot = ProjectSnapshot(
            project: Fixture.focus,
            people: Fixture.people,
            tasks: [taskValue],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus],
            snapshots: [Fixture.focus.id: snapshot]
        )
        let model = contextModel(client: client)
        await model.bootstrap()

        await model.moveScheduleTask(
            taskID: "multi-day",
            toAssigneeID: "person-noah",
            date: try XCTUnwrap(FixtureDate.date(from: "2026-11-16", calendar: calendar))
        )

        let envelopes = await client.recordedEnvelopes
        guard case let .move(command) = try XCTUnwrap(envelopes.last?.command) else {
            return XCTFail("Expected move command")
        }
        XCTAssertEqual(command.assigneeIDs, ["person-noah"])
        XCTAssertEqual(command.startDate, "2026-11-16")
        XCTAssertEqual(command.dueDate, "2026-11-18")
    }

    func testResizeScheduleTaskClampsCrossDayInvariant() async throws {
        let calendar = projectCalendar
        let taskValue = task(
            id: "resize",
            title: "Resize",
            start: "2026-11-13",
            due: "2026-11-15"
        )
        let snapshot = ProjectSnapshot(
            project: Fixture.focus,
            people: Fixture.people,
            tasks: [taskValue],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus],
            snapshots: [Fixture.focus.id: snapshot]
        )
        let model = contextModel(client: client)
        await model.bootstrap()

        await model.resizeScheduleTask(
            taskID: "resize",
            edge: .start,
            date: try XCTUnwrap(FixtureDate.date(from: "2026-11-20", calendar: calendar))
        )
        var envelopes = await client.recordedEnvelopes
        guard case let .move(startCommand) = try XCTUnwrap(envelopes.last?.command) else {
            return XCTFail("Expected move command")
        }
        XCTAssertEqual(startCommand.startDate, "2026-11-15")
        XCTAssertEqual(startCommand.dueDate, "2026-11-15")

        await model.resizeScheduleTask(
            taskID: "resize",
            edge: .end,
            date: try XCTUnwrap(FixtureDate.date(from: "2026-11-10", calendar: calendar))
        )
        envelopes = await client.recordedEnvelopes
        guard case let .move(endCommand) = try XCTUnwrap(envelopes.last?.command) else {
            return XCTFail("Expected move command")
        }
        XCTAssertEqual(endCommand.startDate, "2026-11-13")
        XCTAssertEqual(endCommand.dueDate, "2026-11-13")
    }

    func testLargeScheduleDatasetLaysOutFiftyPeopleThirtyDaysTwentyTasksEach() {
        let calendar = projectCalendar
        let days = makeDays(start: "2026-11-01", count: 30, calendar: calendar)
        var totalSlices = 0

        for personIndex in 0..<50 {
            let tasks = (0..<20).map { taskIndex in
                let startOffset = taskIndex % 24
                let duration = (taskIndex % 4) + 1
                let start = KshiftDate.isoString(
                    from: days[startOffset],
                    calendar: calendar
                )
                let due = KshiftDate.isoString(
                    from: calendar.date(
                        byAdding: .day,
                        value: duration - 1,
                        to: days[startOffset]
                    ) ?? days[startOffset],
                    calendar: calendar
                )
                return task(
                    id: "person-\(personIndex)-task-\(taskIndex)",
                    title: "Task \(personIndex)-\(taskIndex)",
                    start: start,
                    due: due,
                    priority: TaskPriority.allCases[taskIndex % TaskPriority.allCases.count]
                )
            }
            totalSlices += PeopleScheduleLayout.slices(
                for: tasks,
                days: days,
                calendar: calendar
            ).count
        }

        XCTAssertEqual(totalSlices, 1_000)
    }

    func testMarkerFocusMovesPeriodAndScrollAnchorToTaskStart() async throws {
        let context = try makeContext()
        defer { context.cleanup() }
        let model = context.model()
        await model.bootstrap()
        model.selectDate(try XCTUnwrap(FixtureDate.date(from: "2026-11-13", calendar: model.projectCalendar)))

        let futureTask = task(
            id: "future",
            title: "Future task",
            start: "2026-12-03",
            due: "2026-12-05"
        )
        model.focusSchedule(on: futureTask)

        XCTAssertEqual(model.selectedDateString, "2026-12-03")
        XCTAssertEqual(model.scheduleScrollAnchorDayID, "2026-12-03")
        XCTAssertTrue(model.scheduleDays.contains {
            KshiftDate.isoString(from: $0, calendar: model.projectCalendar) == "2026-12-03"
        })
    }

    private var projectCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        return calendar
    }

    private func makeContext() throws -> TestContext {
        let suiteName = "PeopleScheduleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let now = try XCTUnwrap(FixtureDate.date(from: fixtureDate, calendar: projectCalendar))
        return TestContext(
            suiteName: suiteName,
            defaults: defaults,
            now: now,
            projectCalendar: projectCalendar
        )
    }

    private func contextModel(client: FakeKshiftClient? = nil) -> AppModel {
        let defaults = UserDefaults(suiteName: "PeopleScheduleTests.search.\(UUID().uuidString)")!
        return AppModel(
            client: client ?? Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { FixtureDate.date(from: self.fixtureDate, calendar: self.projectCalendar) ?? .now },
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
    }

    private func makeDays(start: String, count: Int, calendar: Calendar) -> [Date] {
        let startDate = FixtureDate.date(from: start, calendar: calendar)!
        return (0..<count).map {
            calendar.date(byAdding: .day, value: $0, to: startDate)!
        }
    }

    private func task(
        id: String,
        title: String,
        notes: String = "",
        start: String,
        due: String,
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        tags: [String] = []
    ) -> TaskItem {
        Fixture.task(
            id: id,
            projectID: Fixture.focus.id,
            title: title,
            notes: notes,
            status: status,
            priority: priority,
            dateValue: due,
            startValue: start,
            tags: tags
        )
    }

    private struct TestContext {
        let suiteName: String
        let defaults: UserDefaults
        let now: Date
        let projectCalendar: Calendar

        @MainActor
        func model() -> AppModel {
            AppModel(
                client: Fixture.client(),
                platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                now: { now },
                preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
            )
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    private typealias FixtureDate = KshiftDate
}
