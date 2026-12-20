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

    func testPredictionControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-tools-fixture"]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons["cx.predictions"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let bar = app.navigationBars["Predictions"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["cx.phrases"].firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Predictions"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["cx.hidden"].tap()
        let hidden = app.navigationBars["Hidden suggestions"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 4))
        app.swipeRight()
        XCTAssertTrue(bar.waitForExistence(timeout: 4))
        let vocabulary = app.buttons["cx.vocabulary"]
        XCTAssertTrue(vocabulary.waitForExistence(timeout: 4))
        if !vocabulary.isHittable { app.swipeUp() }
        vocabulary.tap()
        XCTAssertTrue(app.navigationBars["Shared vocabulary"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.textFields["Word or phrase"].exists)
    }

    func testOfflineReviewAndSelectiveApply() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-proofread-fixture"]
        app.launch()
        defer { app.terminate() }
        let button = app.buttons["Proofread offline"]
        XCTAssertTrue(button.waitForExistence(timeout: 6))
        button.tap()
        let fix = app.buttons["cx.proofread.issue.0"].firstMatch
        XCTAssertTrue(fix.waitForExistence(timeout: 4))
        fix.tap()
        XCTAssertEqual(app.staticTexts["cx.draft"].label, "I saw a apple and the the pear.")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Proofread"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["Apply"].tap()
        XCTAssertEqual(app.staticTexts["cx.draft"].label, "I saw a apple and the pear.")
    }

    func testHoldSuggestionWhileToolsAreVisible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--snap-state", "full-keyboard-strip-two", "--keyboard-layout", "en"]
        app.launch()
        defer { app.terminate() }
        let word = app.buttons["lot"].firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 8))
        let tools = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cx-toolbar-"))
        XCTAssertTrue(tools.firstMatch.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Toolbar with suggestions"
        attachment.lifetime = .keepAlways
        add(attachment)
        word.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Never suggest"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(tools.firstMatch.exists)
        app.buttons["Dismiss"].firstMatch.tap()
        XCTAssertTrue(tools.firstMatch.waitForExistence(timeout: 3))
    }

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
