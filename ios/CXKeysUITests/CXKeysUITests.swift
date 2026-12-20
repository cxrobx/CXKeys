import XCTest

@MainActor
final class CXKeysUITests: XCTestCase {
    #if !CX_PERSONAL
    func testInstalledUltraModelPicker() {
        let app = XCUIApplication()
        app.launchArguments = ["--snap-state", "settings-dictation-model-multilingual-ready"]
        app.launch()
        defer { app.terminate() }
        let ultra = app.buttons["Parakeet Ultra"].firstMatch
        XCTAssertTrue(app.staticTexts["Dictation"].firstMatch.waitForExistence(timeout: 8) || ultra.exists)
        for _ in 0..<7 where !ultra.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(ultra.isHittable)
        XCTAssertTrue(app.buttons["Parakeet V2"].firstMatch.exists)
        let detail = app.staticTexts["speech-model-choice-detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        XCTAssertTrue(detail.label.contains("Installed on this iPhone"), detail.label)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Ultra model picker"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif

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
