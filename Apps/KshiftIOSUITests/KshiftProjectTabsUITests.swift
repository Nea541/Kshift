import XCTest

final class KshiftProjectTabsUITests: XCTestCase {
    func testProjectLauncherOpensExistingProjectInSecondTab() {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["project-tabs"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["new-project-tab"].waitForExistence(timeout: 5), app.debugDescription)

        app.buttons["new-project-tab"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["project-launcher"].waitForExistence(timeout: 5), app.debugDescription)

        let customer = app.descendants(matching: .any)["launcher-project-project-customer"]
        XCTAssertTrue(customer.waitForExistence(timeout: 5), app.debugDescription)
        customer.buttons["打开"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["project-tab-project-focus"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["project-tab-project-customer"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Customer Follow-up"].waitForExistence(timeout: 5), app.debugDescription)
        attachScreenshot(app, named: "ios-project-tabs")
    }

    func testCreateProjectAndGitHubPendingEntryAreVisible() {
        let app = launch()
        app.buttons["new-project-tab"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["project-launcher"].waitForExistence(timeout: 5), app.debugDescription)

        app.buttons["创建项目"].tap()
        let name = app.textFields["create-project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap()
        name.typeText("Release Train")
        app.buttons["create-project-submit"].tap()
        XCTAssertTrue(app.staticTexts["Release Train"].waitForExistence(timeout: 8), app.debugDescription)

        app.buttons["new-project-tab"].tap()
        app.buttons["GitHub 导入"].tap()
        XCTAssertTrue(app.textFields["github-import-repository-id"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["GitHub 是当前唯一外部导入源"].waitForExistence(timeout: 5), app.debugDescription)
        attachScreenshot(app, named: "ios-project-launcher-github")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KSHIFT_DEMO_MODE"] = "1"
        app.launchEnvironment["KSHIFT_RESET_PLANNER_VIEW_STATE"] = "1"
        app.launch()
        return app
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
