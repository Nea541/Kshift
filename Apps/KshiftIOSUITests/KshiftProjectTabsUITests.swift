import XCTest

@MainActor
final class KshiftProjectTabsUITests: XCTestCase {
    func testPersonalHomeStaysIndependentUntilExplicitProjectOpen() {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["project-launcher"].waitForExistence(timeout: 8), app.debugDescription)
        let personalHomeTab = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "个人空间，个人空间主页")
        ).firstMatch
        XCTAssertTrue(personalHomeTab.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(personalHomeTab.value as? String, "已激活", app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["project-tab-project-focus"].exists)

        openInitialProjectFromPersonalHomeIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["project-tab-project-focus"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["project-launcher"].exists)
    }

    func testProjectLauncherOpensExistingProjectInSecondTab() {
        let app = launch()
        openInitialProjectFromPersonalHomeIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["project-tabs"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["new-project-tab"].waitForExistence(timeout: 5), app.debugDescription)

        app.buttons["new-project-tab"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["project-launcher"].waitForExistence(timeout: 5), app.debugDescription)

        let customer = app.descendants(matching: .any)["launcher-project-project-customer"]
        XCTAssertTrue(customer.waitForExistence(timeout: 5), app.debugDescription)
        customer.buttons["launcher-open-project-customer"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["project-tab-project-focus"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["project-tab-project-customer"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Customer Follow-up"].waitForExistence(timeout: 5), app.debugDescription)
        attachScreenshot(app, named: "ios-project-tabs")
    }

    func testCreateProjectAndGitHubImportSelectionAreVisible() {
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
        XCTAssertTrue(app.staticTexts["GitHub 是当前唯一外部导入源"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["github-repository-101"].waitForExistence(timeout: 8), app.debugDescription)
        attachScreenshot(app, named: "ios-project-launcher-github-repositories")
    }

    func testGitHubRepositoryImportReachesBackfillTab() {
        let app = launch()
        openGitHubImport(app)

        let repository = app.descendants(matching: .any)["github-repository-101"]
        XCTAssertTrue(repository.waitForExistence(timeout: 8), app.debugDescription)
        repository.tap()
        XCTAssertTrue(app.textFields["github-import-project-name"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["github-import-submit"].tap()

        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "首次回填"))
                .firstMatch.waitForExistence(timeout: 8),
            app.debugDescription
        )
        attachScreenshot(app, named: "ios-github-import-backfill")
    }

    func testGitHubReauthorizationStateIsExplicit() {
        let app = launch(gitHubState: "reauth")
        openGitHubImport(app)

        XCTAssertTrue(app.staticTexts["GitHub 授权需要更新"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["github-import-open-authorization"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["github-import-recheck-authorization"].waitForExistence(timeout: 5), app.debugDescription)
        attachScreenshot(app, named: "ios-github-import-reauthorization")
    }

    func testGitHubStaleBindingShowsRecoveryBanner() {
        let app = launch(gitHubState: "stale")
        openGitHubImport(app)

        let repository = app.descendants(matching: .any)["github-repository-101"]
        XCTAssertTrue(repository.waitForExistence(timeout: 8), app.debugDescription)
        repository.tap()
        app.buttons["github-import-submit"].tap()

        XCTAssertTrue(app.staticTexts["GitHub 同步已过期"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["github-sync-reconcile"].waitForExistence(timeout: 5), app.debugDescription)
        attachScreenshot(app, named: "ios-github-import-stale")
    }

    private func openGitHubImport(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["new-project-tab"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["new-project-tab"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["project-launcher"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["GitHub 导入"].tap()
    }

    private func launch(gitHubState: String = "active") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KSHIFT_DEMO_MODE"] = "1"
        app.launchEnvironment["KSHIFT_RESET_PLANNER_VIEW_STATE"] = "1"
        app.launchEnvironment["KSHIFT_GITHUB_IMPORT_DEMO_STATE"] = gitHubState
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
