import XCTest

@MainActor
final class CXKeysUITests: XCTestCase {
    func testTools() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-tools-fixture"]
        for (identifier, title) in [("layout", "Layout"), ("library", "Library"), ("writing", "Writing"), ("sync", "iCloud sync")] {
            app.launch()
            let row = app.buttons["cx." + identifier]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5), title)
            if identifier == "library" {
                let snippet = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", ";demo")).firstMatch
                XCTAssertTrue(snippet.waitForExistence(timeout: 5))
                snippet.tap()
                XCTAssertTrue(app.textFields["Trigger, e.g. ;addr"].waitForExistence(timeout: 4))
                app.buttons["Cancel"].tap()
            }
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = title
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }
    }
}
