import XCTest

@MainActor
func openInitialProjectFromPersonalHomeIfNeeded(
    in app: XCUIApplication,
    matchingProjectName: String? = nil,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let projectSwitcher = app.buttons["project-switcher"].firstMatch
    if projectSwitcher.exists {
        return
    }

    let launcher = app.descendants(matching: .any)["project-launcher"].firstMatch
    XCTAssertTrue(
        launcher.waitForExistence(timeout: 12),
        "Expected personal home project launcher before explicit project selection.\n\(app.debugDescription)",
        file: file,
        line: line
    )

    let anyOpenButton = app.buttons.matching(
        NSPredicate(format: "label BEGINSWITH %@", "打开 ")
    ).firstMatch
    var openButton: XCUIElement?
    if let matchingProjectName {
        let namedButton = app.buttons.matching(
            NSPredicate(format: "label == %@", "打开 \(matchingProjectName)")
        ).firstMatch
        if namedButton.waitForExistence(timeout: 8) {
            openButton = namedButton
        }
    }
    if openButton == nil {
        let preferredButton = app.buttons["launcher-open-project-focus"].firstMatch
        if preferredButton.waitForExistence(timeout: 2) {
            openButton = preferredButton
        } else {
            openButton = anyOpenButton
        }
    }

    let button = openButton ?? anyOpenButton
    XCTAssertTrue(button.waitForExistence(timeout: 8), app.debugDescription, file: file, line: line)
    button.tap()
    XCTAssertTrue(
        projectSwitcher.waitForExistence(timeout: 12),
        "Explicit project selection did not open the planner.\n\(app.debugDescription)",
        file: file,
        line: line
    )
}
