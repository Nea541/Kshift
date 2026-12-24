import XCTest

final class KshiftVoiceOverProbeUITests: XCTestCase {
    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func activate(_ element: XCUIElement) {
        element.tap(); sleep(1); element.doubleTap()
    }

    @MainActor
    func testVoiceOverCaptions() throws {
        let app = XCUIApplication()
        app.launchEnvironment["KSHIFT_DEMO_MODE"] = "1"
        app.launchEnvironment["KSHIFT_USE_FFI"] = "0"
        app.launchEnvironment["KSHIFT_RESET_PLANNER_VIEW_STATE"] = "1"
        app.launchEnvironment["KSHIFT_INITIAL_VIEW_MODE"] = "board"
        app.launch()
        openInitialProjectFromPersonalHomeIfNeeded(in: app)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let ok = springboard.buttons["好"].firstMatch
        if ok.waitForExistence(timeout: 2) {
            ok.tap(); sleep(1); ok.doubleTap(); sleep(1)
        }
        sleep(1)
        attach(app, "ios-voiceover-board-loaded")
        let open = app.buttons["open-plan-depth"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 8), app.debugDescription)
        activate(open)
        let gantt = app.buttons["甘特"].firstMatch
        XCTAssertTrue(gantt.waitForExistence(timeout: 8), app.debugDescription)
        activate(gantt)
        let delayed = app.descendants(matching: .any)["plan-depth-gantt-task-e0000000-0000-4000-8000-000000000003"].firstMatch
        XCTAssertTrue(delayed.waitForExistence(timeout: 8), app.debugDescription)
        delayed.tap()
        sleep(2)
        attach(app, "ios-voiceover-factual-delay-caption")
    }

    @MainActor
    func testVoiceOverPredictionAndFactCaptions() throws {
        let env = ProcessInfo.processInfo.environment
        guard let endpoint = env["KSHIFT_R3_EVIDENCE_ENDPOINT"],
              let token = env["KSHIFT_TOKEN"], let ca = env["KSHIFT_CA_PEM"],
              let actor = env["KSHIFT_ACTOR_ID"]
        else { throw XCTSkip("Dedicated R3 live fixture is not configured.") }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "KSHIFT_DEMO_MODE": "0", "KSHIFT_ENDPOINT": endpoint,
            "KSHIFT_TOKEN": token, "KSHIFT_CA_PEM": ca, "KSHIFT_ACTOR_ID": actor,
            "KSHIFT_TLS_DOMAIN": "localhost", "KSHIFT_RESET_PLANNER_VIEW_STATE": "1",
            "KSHIFT_INITIAL_VIEW_MODE": "board",
        ]
        app.launch()
        openInitialProjectFromPersonalHomeIfNeeded(in: app)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let ok = springboard.buttons["好"].firstMatch
        if ok.waitForExistence(timeout: 2) {
            ok.tap(); sleep(1); ok.doubleTap(); sleep(1)
        }
        let open = app.buttons["open-plan-depth"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 12), app.debugDescription)
        activate(open)
        let gantt = app.buttons["甘特"].firstMatch
        XCTAssertTrue(gantt.waitForExistence(timeout: 8), app.debugDescription)
        activate(gantt)
        let predicted = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "plan-depth-prediction-")
        ).firstMatch
        XCTAssertTrue(predicted.waitForExistence(timeout: 8), app.debugDescription)
        predicted.tap()
        sleep(2)
        attach(app, "ios-voiceover-predicted-delay-live-caption")
        let factual = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "plan-depth-gantt-task-", "延期 ")
        ).firstMatch
        XCTAssertTrue(factual.waitForExistence(timeout: 8), app.debugDescription)
        factual.tap()
        sleep(2)
        attach(app, "ios-voiceover-factual-delay-live-caption")
    }
}
