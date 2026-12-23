import XCTest

/// Drives the real catalog: launch on a story, use the story, change controls, see the preview
/// follow, and get the overrides back after a relaunch.
final class CatalogUITests: XCTestCase {
    @MainActor
    func testStoryboardStoryFollowsItsControls() throws {
        // The app keeps its state in its own container; a path in the runner's container is not
        // writable from the app, so the test resets the story's overrides instead.
        let app = XCUIApplication()
        app.launchArguments = ["--select", "design-system-uikit/profile--default"]
        app.launch()

        let inspector = app.buttons["uilens.inspector"]
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "Controls are reachable next to the story")
        inspector.tap()
        // The side tab is restored from the last session, which may have left Tests open.
        let controlsTab = app.segmentedControls.buttons["Controls"]
        // A busy machine can lose a tap that comes while the app is still launching.
        if !controlsTab.waitForExistence(timeout: 15) { inspector.tap() }
        XCTAssertTrue(controlsTab.waitForExistence(timeout: 15), "the button opens the controls")
        // Tapped only when needed: a tap while the sheet is still sliding in can land outside it
        // and dismiss it.
        if !controlsTab.isSelected { controlsTab.tap() }
        let resetAll = app.buttons["uilens.controls.resetAll"]
        if resetAll.waitForExistence(timeout: 5), resetAll.isEnabled { resetAll.tap() }
        XCTAssertTrue(app.staticTexts["Ada Lovelace"].waitForExistence(timeout: 5))

        // The half-height sheet leaves the story live behind it.
        let following = app.switches["uilens.control.isFollowing"]
        XCTAssertTrue(following.waitForExistence(timeout: 10))
        following.tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5), "the preview follows the switch")
        following.tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))

        let name = app.textViews["uilens.control.name"].exists ? app.textViews["uilens.control.name"] : app.textFields["uilens.control.name"]
        // A plain tap puts the caret at the start of a multi-line field; tap past the text instead.
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        name.typeText(" II")
        XCTAssertTrue(app.buttons["uilens.reset.name"].waitForExistence(timeout: 5), "the edit became an override")
        XCTAssertEqual(name.value as? String, "Ada Lovelace II")

        // Typing raises the sheet over the story, so check the result where it must also hold:
        // after a relaunch (the Mode B path), restored into the preview.
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Ada Lovelace II"].waitForExistence(timeout: 10), "the override was saved and restored")

        // Tap the story's own button: the scene's action reaches the Actions log.
        app.buttons["profile.follow"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5), "the scene's own action ran")
        XCTAssertTrue(app.staticTexts["onFollow"].waitForExistence(timeout: 5), "the callback is logged")

        inspector.tap()
        if resetAll.waitForExistence(timeout: 5), resetAll.isEnabled { resetAll.tap() }
    }
}
