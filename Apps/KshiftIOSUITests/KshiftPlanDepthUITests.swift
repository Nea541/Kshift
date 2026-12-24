import XCTest

final class KshiftPlanDepthUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPlanDepthFlowAndAccessibilityAudit() throws {
        let app = XCUIApplication()
        app.launchEnvironment["KSHIFT_DEMO_MODE"] = "1"
        app.launchEnvironment["KSHIFT_USE_FFI"] = "0"
        app.launchEnvironment["KSHIFT_RESET_PLANNER_VIEW_STATE"] = "1"
        app.launch()
        openInitialProjectFromPersonalHomeIfNeeded(in: app)

        let board = app.buttons["看板"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 8))
        board.tap()

        let openPlanDepth = app.buttons["open-plan-depth"]
        XCTAssertTrue(openPlanDepth.waitForExistence(timeout: 8))
        openPlanDepth.tap()

        XCTAssertTrue(app.staticTexts["计划深度"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons.matching(identifier: "甘特").firstMatch.exists)

        app.buttons["甘特"].tap()
        XCTAssertTrue(app.staticTexts["跨日排期"].waitForExistence(timeout: 3))
        let ganttScroll = app.scrollViews["plan-depth-gantt-scroll"].firstMatch
        if ganttScroll.exists {
            ganttScroll.swipeLeft()
        }
        let delayedRow = app.descendants(matching: .any)[
            "plan-depth-gantt-task-e0000000-0000-4000-8000-000000000003"
        ].firstMatch
        XCTAssertTrue(delayedRow.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(
            delayedRow.label.contains("延期 2 天") || delayedRow.value as? String == "延期 2 天",
            delayedRow.debugDescription
        )
        attachScreenshot(app, name: "ios-gantt-delay")

        delayedRow.tap()
        XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout: 3))
        attachScreenshot(app, name: "ios-delay-task-detail")
        let rescheduleButton = app.buttons[
            "plan-depth-reschedule-e0000000-0000-4000-8000-000000000003"
        ].firstMatch
        XCTAssertTrue(rescheduleButton.waitForExistence(timeout: 3), app.debugDescription)
        rescheduleButton.tap()
        XCTAssertTrue(app.staticTexts["修改排期"].waitForExistence(timeout: 3))
        app.swipeUp()
        attachScreenshot(app, name: "ios-reschedule-editor")
        app.buttons["取消"].firstMatch.tap()
        app.buttons["关闭"].firstMatch.tap()

        app.buttons["历史"].tap()
        XCTAssertTrue(app.staticTexts["审计与回退"].waitForExistence(timeout: 3))

        app.buttons["报告"].tap()
        XCTAssertTrue(app.staticTexts["尚未生成报告"].waitForExistence(timeout: 3))
        app.buttons["生成报告"].tap()
        XCTAssertTrue(app.staticTexts["来源 r7"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["close-plan-depth"].firstMatch.exists)

        var unexpectedIssues: [String] = []
        try app.performAccessibilityAudit(
            for: [
                .contrast,
                .dynamicType,
                .hitRegion,
                .textClipped,
                .sufficientElementDescription,
            ]
        ) { issue in
            let label = issue.element?.label ?? ""
            let identifier = issue.element?.identifier ?? ""
            let elementType = issue.element.map { String(describing: $0.elementType) } ?? ""
            let waivedNativeToolbarClose = identifier == "close-plan-depth"
                && (issue.auditType == .contrast || issue.auditType == .dynamicType)
            if !waivedNativeToolbarClose {
                unexpectedIssues.append(
                    "\(issue.compactDescription): \(issue.detailedDescription) [\(label)] id=\(identifier) type=\(elementType)"
                )
            }
            return true
        }
        XCTAssertTrue(unexpectedIssues.isEmpty, unexpectedIssues.joined(separator: "\n"))
    }

    @MainActor
    func testLiveLinkedPreviewAndPredictionLabels() throws {
        let env = ProcessInfo.processInfo.environment
        guard let endpoint = env["KSHIFT_R3_EVIDENCE_ENDPOINT"],
              let token = env["KSHIFT_TOKEN"], let ca = env["KSHIFT_CA_PEM"],
              let actor = env["KSHIFT_ACTOR_ID"], let root = env["KSHIFT_R3_ROOT_TASK_ID"]
        else { throw XCTSkip("Dedicated R3 PostgreSQL/TLS fixture is not configured.") }
        let mode = env["KSHIFT_R3_LIVE_PHASE"] ?? "linked"
        let fixtureReason = env["KSHIFT_R3_LIVE_REASON"] ?? "Linked UI verification"
        let app = XCUIApplication()
        app.launchEnvironment = [
            "KSHIFT_DEMO_MODE": "0", "KSHIFT_ENDPOINT": endpoint, "KSHIFT_TOKEN": token,
            "KSHIFT_CA_PEM": ca, "KSHIFT_ACTOR_ID": actor, "KSHIFT_TLS_DOMAIN": "localhost",
            "KSHIFT_RESET_PLANNER_VIEW_STATE": "1", "KSHIFT_INITIAL_VIEW_MODE": "board",
        ]
        for key in ["KSHIFT_R3_LIVE_REASON", "KSHIFT_R3_LIVE_RECEIPT"] {
            if let value = env[key] { app.launchEnvironment[key] = value }
        }
        if env["KSHIFT_R3_LIVE_LARGE_TEXT"] == "1" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        for key in ["KSHIFT_E2E_GUI_TASK", "KSHIFT_E2E_GUI_RECEIPT", "KSHIFT_NOW"] {
            if let value = env[key] { app.launchEnvironment[key] = value }
        }
        app.launch()
        openInitialProjectFromPersonalHomeIfNeeded(
            in: app,
            matchingProjectName: "R3 Linkage Fixture"
        )
        let project = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "project-switcher", "R3 Linkage Fixture")
        ).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 15), app.debugDescription)
        if mode == "ordinary" {
            let id = try XCTUnwrap(env["KSHIFT_R3_LIVE_CONTROL_ID"])
            let button = app.buttons["toggle-task-\(id)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
            let before = button.label
            button.tap()
            expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: button)
            waitForExpectations(timeout: 8)
            return
        }
        app.buttons["open-plan-depth"].tap()
        let gantt = app.buttons["甘特"]
        XCTAssertTrue(gantt.waitForExistence(timeout: 8))
        gantt.tap()
        let expected = app.staticTexts["plan-depth-prediction-\(root)"]
        XCTAssertTrue(expected.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(expected.label.contains("预计延期"), expected.label)
        let unknown = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "预计延期未知：缺少可信的计划起止日期")).firstMatch
        XCTAssertTrue(unknown.exists, app.debugDescription)
        if mode == "observe" {
            // XXXL can put all Gantt rows below the first viewport. Preserve the
            // unknown AX assertion above, then make the actual estimate visible.
            let scroll = app.scrollViews["plan-depth-content-scroll"].firstMatch
            XCTAssertTrue(scroll.exists, app.debugDescription)
            func estimateIsVisible() -> Bool {
                let visible = expected.frame.intersection(scroll.frame)
                return !visible.isNull && visible.height >= expected.frame.height / 2
            }
            for _ in 0..<7 where !estimateIsVisible() {
                scroll.swipeUp()
            }
            XCTAssertTrue(estimateIsVisible(), expected.debugDescription)
            attachScreenshot(app, name: "ios-r3-prediction")
            attachAX(app, name: "ios-r3-observe-ax")
            if env["KSHIFT_R3_LIVE_LARGE_TEXT"] != "1" {
                let missing = try XCTUnwrap(env["KSHIFT_R3_LIVE_UNKNOWN_ID"])
                let missingRow = app.buttons["plan-depth-gantt-task-\(missing)"].firstMatch
                for _ in 0..<6 where !missingRow.isHittable { scroll.swipeDown() }
                XCTAssertTrue(missingRow.isHittable, app.debugDescription)
                missingRow.tap()
                let reason = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "原因：缺少可信的计划起止日期")).firstMatch
                XCTAssertTrue(reason.waitForExistence(timeout: 5), app.debugDescription)
                let window = app.windows.firstMatch.frame
                for _ in 0..<5 where !window.contains(reason.frame) || !reason.isHittable { app.swipeUp() }
                XCTAssertTrue(window.contains(reason.frame) && reason.isHittable, reason.debugDescription)
                attachScreenshot(app, name: "ios-r3-unknown-visible")
            }
            return
        }
        attachScreenshot(app, name: "ios-r3-prediction")

        let rootRow = app.descendants(matching: .any)["plan-depth-gantt-task-\(root)"].firstMatch
        rootRow.tap()
        if env["KSHIFT_R3_LIVE_PHASE"] != nil {
            let lowerBound = app.staticTexts["下界按当前完整计划工期计算，不是剩余工时估算。"].firstMatch
            XCTAssertTrue(lowerBound.waitForExistence(timeout: 5), app.debugDescription)
        }
        let reschedule = app.buttons["plan-depth-reschedule-\(root)"]
        XCTAssertTrue(reschedule.waitForExistence(timeout: 5), app.debugDescription)
        if !reschedule.isHittable { app.swipeUp() }
        reschedule.tap()
        let shift = app.buttons["plan-depth-shift-one-day"]
        if !shift.isHittable { app.swipeUp() }
        shift.tap()
        let reason = app.descendants(matching: .any)["plan-depth-reschedule-reason"].firstMatch
        if !reason.isHittable { app.swipeUp() }
        reason.tap()
        reason.typeText(fixtureReason)
        if mode == "single" {
            let save = app.buttons["plan-depth-save-reschedule"]
            if !save.isHittable { app.swipeUp() }
            XCTAssertTrue(save.isEnabled, app.debugDescription)
            save.tap()
            XCTAssertTrue(rootRow.waitForExistence(timeout: 10), app.debugDescription)
            attachScreenshot(app, name: "ios-r3-single-committed")
            attachAX(app, name: "ios-r3-single-ax")
            return
        }
        let preview = app.buttons["plan-depth-preview-linked"]
        if !preview.isHittable { app.swipeUp() }
        XCTAssertTrue(preview.isEnabled)
        preview.tap()
        let heading = app.staticTexts["确认联动改期：2 个任务"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), app.debugDescription)
        attachScreenshot(app, name: "ios-r3-linked-preview")
        let confirm = app.buttons["plan-depth-confirm-linked"]
        if !confirm.isHittable { app.swipeUp() }
        if mode == "stale" {
            let endpoint = try XCTUnwrap(env["KSHIFT_R3_LIVE_RENDEZVOUS"])
            let url = try XCTUnwrap(URL(string: endpoint))
            let ready = XCTestExpectation(description: "Competing ordinary write committed")
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            URLSession.shared.dataTask(with: request) { _, response, error in
                if error == nil && (response as? HTTPURLResponse)?.statusCode == 204 { ready.fulfill() }
            }.resume()
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 22), .completed)
            XCTAssertTrue(heading.exists, app.debugDescription)
            confirm.tap()
            let conflict = app.staticTexts["项目或预览已变化。请刷新后重新预览并确认。"].firstMatch
            XCTAssertTrue(conflict.waitForExistence(timeout: 12), app.debugDescription)
            XCTAssertFalse(heading.exists, app.debugDescription)
            attachAX(app, name: "ios-r3-stale-ax")
            attachScreenshot(app, name: "ios-r3-stale-conflict")
            return
        }
        confirm.tap()
        XCTAssertTrue(rootRow.waitForExistence(timeout: 10), app.debugDescription)
        let factualDelay = env["KSHIFT_R3_LIVE_FACTUAL_DELAY"] ?? "1"
        let factualLabel = "延期 \(factualDelay) 天"
        let factual = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", factualLabel, factualLabel)
        expectation(for: factual, evaluatedWith: rootRow)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(expected.waitForExistence(timeout: 10))
        XCTAssertTrue(expected.label.contains("预计延期"))
        XCTAssertFalse(rootRow.label.contains("预计延期"), rootRow.debugDescription)
        attachScreenshot(app, name: "ios-r3-linked-committed")
        attachAX(app, name: "ios-r3-linked-ax")
    }

    private func attachAX(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
