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

    func testGIFPlaybackAndPause() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-gif-fixture"]
        app.launch()
        defer { app.terminate() }
        let tile = app.buttons["Copy GIF, Sample 0"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        let pause = app.buttons["Pause GIFs"]
        let play = app.buttons["Play GIFs"]
        if play.exists { play.tap() }
        XCTAssertTrue(pause.waitForExistence(timeout: 3))

        // Check actual pixels. A timer or a new frame index alone doesn't prove SwiftUI drew it.
        func redFrame(_ button: XCUIElement) throws -> Bool {
            let image = try XCTUnwrap(button.screenshot().image.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            let space = CGColorSpaceCreateDeviceRGB()
            return try pixel.withUnsafeMutableBytes { bytes in
                let ctx = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                XCTAssertGreaterThan(abs(Int(bytes[0]) - Int(bytes[2])), 100)
                return bytes[0] > bytes[2]
            }
        }
        func verifyMovement(_ tile: XCUIElement) async throws {
            XCTAssertTrue(tile.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            let first = try redFrame(tile)
            for _ in 0..<6 {
                try await Task.sleep(for: .milliseconds(145))
                if try redFrame(tile) != first { return }
            }
            XCTFail("The preview stayed on one frame")
        }
        try await verifyMovement(tile)
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 3))
        let held = try redFrame(tile)
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(145))
            XCTAssertEqual(try redFrame(tile), held)
        }
        play.tap()
        try await verifyMovement(tile)
        let strip = app.scrollViews["cx.gif.results"]
        let last = app.buttons["Copy GIF, Sample 23"].firstMatch
        for _ in 0..<3 {
            strip.swipeLeft(velocity: .fast)
            if last.exists && last.isEnabled && strip.frame.contains(last.frame) { break }
        }
        try await verifyMovement(last)
        for _ in 0..<3 {
            strip.swipeRight(velocity: .fast)
            if tile.exists && tile.isEnabled && strip.frame.contains(tile.frame) { break }
        }
        try await verifyMovement(tile)

        // Lay out the unmodified strip at the other keyboard widths. Sample a
        // fully visible tile near the far edge without scrolling to it.
        for (width, height, index) in [(320, 205, 3), (390, 285, 3), (669, 285, 7), (951, 285, 13)] {
            app.terminate()
            app.launchEnvironment["CX_GIF_WIDTH"] = String(width)
            app.launchEnvironment["CX_GIF_HEIGHT"] = String(height)
            app.launch()
            let edge = app.buttons["Copy GIF, Sample \(index)"].firstMatch
            XCTAssertTrue(edge.waitForExistence(timeout: 8))
            if play.exists { play.tap() }
            try await verifyMovement(edge)
            recordGIFScreen(app, "Grid-\(width)")
        }
    }

    private func recordGIFScreen(_ app: XCUIApplication, _ label: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testGIFKeywordSearchAndCollections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-gif-fixture"]
        app.launch()
        defer { app.terminate() }
        let search = app.buttons["Search GIFs"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        for key in ["c", "a", "r", "delete", "t", "search"] {
            let button = app.descendants(matching: .any)["cx.gif.key." + key].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 3), key)
            if key == "search" { recordGIFScreen(app, "Search-pad") }
            button.tap()
        }
        let cat = app.buttons["Copy GIF, cat 0"].firstMatch
        XCTAssertTrue(cat.waitForExistence(timeout: 4))
        cat.tap()
        XCTAssertTrue(app.staticTexts["Copied · Paste in your app"].firstMatch.waitForExistence(timeout: 2))
        cat.press(forDuration: 0.8)
        let save = app.buttons["Add to Favorites"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        save.tap()
        for tab in ["Favorites", "Recent"] {
            app.buttons[tab].firstMatch.tap()
            XCTAssertTrue(app.buttons["Copy GIF, Sample 0"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["Copy GIF, Sample 1"].firstMatch.exists)
        }
        app.buttons["Trending"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Copy GIF, Sample 1"].firstMatch.waitForExistence(timeout: 3))
    }

    func testTools() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-tools-fixture"]
        for (identifier, title) in [("layout", "Layout"), ("gifSettings", "GIF search"), ("library", "Library"), ("writing", "Writing"), ("sync", "iCloud sync")] {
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
