import KshiftPresentation
import Testing

struct WorkflowCockpitTests {
    @Test func everySnapshotUsesTheSameDownstreamLockRule() async throws {
        let fixture = WorkflowCockpitFixture()
        var snapshot = await fixture.load()
        #expect(snapshot.nodes.map(\.id) == WorkflowStage.allCases)
        #expect(snapshot.initialSelection == .review)

        for active in WorkflowStage.allCases.dropFirst() {
            #expect(snapshot.activeStage == active)
            let activeIndex = try #require(snapshot.nodes.firstIndex { $0.id == active })
            for (index, node) in snapshot.nodes.enumerated() {
                #expect(node.railState == (index < activeIndex ? .completed : index == activeIndex ? .active : .locked))
                #expect(node.railState.isSelectable == (index <= activeIndex))
                if index != activeIndex {
                    guard case .none = node.action else { Issue.record("Inactive node exposes an action"); continue }
                }
            }
            #expect(snapshot.adjacentSelectableStage(to: active, offset: 1) == nil)
            #expect(snapshot.adjacentSelectableStage(to: active, offset: -1) == snapshot.nodes[activeIndex - 1].id)
            snapshot = try await advance(fixture, snapshot)
        }
        #expect(snapshot.activeStage == nil)
        #expect(snapshot.initialSelection == .archive)
        #expect(snapshot.nodes.allSatisfy { $0.railState == .completed })
    }

    @Test func canonicalStatusesReviewGatesAndSingleDRI() async throws {
        #expect(WorkflowItemStatus.allCases.filter { $0 != .unknown }.map(\.rawValue) == ["未开始", "草稿中", "待确认", "已锁定"])
        let fixture = WorkflowCockpitFixture()
        let initial = await fixture.load()
        let review = try #require(initial.node(for: .review))
        #expect(review.items.map(\.title) == ["现状基线", "效率与收益", "市场与竞品", "体验目标", "Demo 原型", "预期效果基线", "净收益结论"])
        #expect(review.items.first?.status == .locked)
        #expect(review.items.dropFirst().allSatisfy { $0.status == .pendingConfirmation })
        #expect(initial.node(for: .solution)?.items.allSatisfy { $0.status == .notStarted } == true)
        let advanced = try await advance(fixture, initial)
        let solution = try #require(advanced.node(for: .solution))
        #expect(solution.items.first?.title == "技术可行性 / 基准")
        #expect(solution.items.first?.status == .draft)
        #expect(solution.items.contains { $0.title == "架构 / 模块" })

        let rows = advanced.nodes.flatMap(\.items)
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(rows.allSatisfy { !$0.dri.isEmpty && !$0.dri.contains(where: { ",，/、&".contains($0) }) })
        #expect(review.items.first?.dri == "产品负责人")
        #expect(review.items.first?.support == "数据分析")
        #expect(!rows.contains { $0.title.contains("写回") })
    }

    @Test func platformCellsFollowTheBoundaryNotHardcodedDefaults() async throws {
        let targets = ["Server", "Custom target"]
        let fixture = WorkflowCockpitFixture(targetPlatforms: targets)
        let snapshot = await fixture.load()
        #expect(snapshot.targetPlatforms == targets)
        for (stage, title) in [(WorkflowStage.supplement, "目标平台"), (.review, "Demo 原型"), (.solution, "平台实现策略")] {
            let item = try #require(snapshot.node(for: stage)?.items.first { $0.title == title })
            #expect(item.platformScope == .targetPlatforms)
            #expect(item.platformScope.labels(targetPlatforms: snapshot.targetPlatforms) == targets)
        }
        for stage in [WorkflowStage.issue, .acceptance, .build, .artifact, .delivery] {
            let node = try #require(snapshot.node(for: stage))
            let perTarget = node.items.compactMap { item -> String? in
                guard case let .target(platform) = item.platformScope else { return nil }
                return platform
            }
            #expect(perTarget == targets)
        }
        #expect(WorkflowPlatformScope.targetPlatforms.labels(targetPlatforms: []).isEmpty)
    }

    @Test func transitionAppendsWritebackWithoutChangingHistoryOrDuplicatingRows() async throws {
        let fixture = WorkflowCockpitFixture()
        let before = await fixture.load()
        let after = try await advance(fixture, before)
        #expect(after.revision == before.revision + 1)
        #expect(after.activeStage == .solution)
        #expect(after.node(for: .review)?.railState == .completed)
        #expect(after.events.dropFirst(2).map(\.id) == before.events.map(\.id))
        #expect(after.events.first?.id == after.latestWriteback?.id)
        #expect(after.latestWriteback?.stage == .review)
        #expect(after.latestWriteback?.kind == .discussionWriteback)
        #expect(after.events.dropFirst().first?.kind == .lifecycle)
        #expect(after.node(for: .review)?.items.count == 7)

        await #expect(throws: WorkflowFixtureError.obsoleteRevision) {
            try await fixture.perform(.init(actionID: "complete-review", expectedRevision: before.revision))
        }
        await #expect(throws: WorkflowFixtureError.actionNotAllowed) {
            try await fixture.perform(.init(actionID: "complete-archive", expectedRevision: after.revision))
        }
        let unchanged = await fixture.load()
        #expect(unchanged.events.map(\.id) == after.events.map(\.id))
        #expect(unchanged.revision == after.revision)
    }

    @Test(arguments: WorkflowFixtureScenario.allCases)
    func providerHealthCarriesNoUnauthorizedOrInventedDocument(_ scenario: WorkflowFixtureScenario) async throws {
        let fixture = WorkflowCockpitFixture(scenario: scenario)
        let snapshot = await fixture.load()
        let review = try #require(snapshot.node(for: .review))
        switch (scenario, review.source.state) {
        case let (.fresh, .fresh(document)), let (.stale, .stale(document, _)):
            #expect(document.comments.map(\.id) == ["comment-1", "comment-2"])
            #expect(Set(([document.body] + document.comments).map(\.deepLink)).count == 3)
        case (.loading, .loading), (.missing, .missing), (.error, .error),
             (.permissionDenied, .permissionDenied), (.unauthorized, .unauthorized):
            #expect(review.source.state.document == nil)
        default:
            Issue.record("Wrong provider state for \(scenario)")
        }
        if scenario == .permissionDenied || scenario == .unauthorized {
            guard case .unavailable = review.action else { Issue.record("Restricted action remained available"); return }
            await #expect(throws: WorkflowFixtureError.actionNotAllowed) {
                try await fixture.perform(.init(actionID: "complete-review", expectedRevision: snapshot.revision))
            }
        }
    }

    private func advance(_ fixture: WorkflowCockpitFixture, _ snapshot: WorkflowCockpitSnapshot) async throws -> WorkflowCockpitSnapshot {
        let node = try #require(snapshot.node(for: snapshot.activeStage))
        guard case let .allowed(action) = node.action else {
            Issue.record("Missing fixture action for \(node.id)")
            throw WorkflowFixtureError.actionNotAllowed
        }
        return try await fixture.perform(.init(actionID: action.id, expectedRevision: snapshot.revision))
    }
}
