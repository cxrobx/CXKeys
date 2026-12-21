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

    func testCreateSearchAndInsertSnippetWithoutChangingDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-panel-fixture"]
        app.launchEnvironment = ["CX_WIDTH": "390", "CX_EMPTY": "1"]
        app.launch()
        defer { app.terminate() }
        let type = app.buttons["cx.library.snippet.type"]
        XCTAssertTrue(type.waitForExistence(timeout: 6))
        recordGIFScreen(app, "Empty snippets")
        type.tap()
        func key(_ name: String) {
            let key = app.descendants(matching: .any)["cx.gif.key." + name].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 4))
            key.tap()
        }
        key("h")
        key("i")
        key("search")
        key("search")
        let card = app.buttons["cx.library.snippet.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        app.buttons["cx.library.snippet.search"].tap()
        key("h")
        recordGIFScreen(app, "Find snippet")
        key("search")
        XCTAssertEqual(app.staticTexts["cx.result"].label, "Draft")
        card.tap()
        XCTAssertEqual(app.staticTexts["cx.result"].label, "hi")
    }

    func testToolTabsAtCoverAndInnerWidths() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-panel-fixture"]
        for (width, height) in [(320, 205), (452, 285), (655, 205), (801, 285)] {
            app.launchEnvironment = ["CX_WIDTH": String(width), "CX_HEIGHT": String(height),
                                     "CX_SOLID": width == 320 ? "1" : "0",
                                     "CX_LIGHT": width == 452 || width == 655 ? "1" : "0"]
            app.launch()
            let card = app.buttons["cx.library.snippet.card"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6))
            XCTAssertTrue(card.isHittable)
            recordGIFScreen(app, "Snippets-\(width)")
            app.buttons["cx.tool.links"].tap()
            let tile = app.buttons["cx.library.link.tile"].firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 3))
            XCTAssertTrue(tile.isHittable)
            recordGIFScreen(app, "Quicklinks-\(width)")
            app.buttons["cx.tool.clipboard"].tap()
            let row = app.buttons["cx.library.clip.row"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3))
            XCTAssertTrue(row.isHittable)
            recordGIFScreen(app, "Clipboard-\(width)")
            if width == 452 {
                row.swipeRight()
                // A partial swipe exposes Pin. A full swipe may already have applied it.
                let pin = app.buttons["Pin"].firstMatch
                if pin.waitForExistence(timeout: 1), pin.isHittable { pin.tap() }
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pinned clip'")).firstMatch.waitForExistence(timeout: 3))
            }
            app.buttons["cx.tool.close"].tap()
            XCTAssertEqual(app.staticTexts["cx.result"].label, "Closed")
            app.terminate()
        }
    }

    func testCompactWritingSurface() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-panel-fixture"]
        app.launchEnvironment = ["CX_TOOL": "ai", "CX_WIDTH": "320", "CX_HEIGHT": "205",
                                 "CX_SELECTION": "I saw a apple and the the pear."]
        app.launch()
        defer { app.terminate() }
        let check = app.buttons["Proofread offline"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        XCTAssertTrue(app.buttons["cx.proofread.issue.0"].firstMatch.waitForExistence(timeout: 3))
        recordGIFScreen(app, "Compact review")
        app.buttons["Apply"].tap()
        XCTAssertEqual(app.staticTexts["cx.result"].label, "I saw an apple and the pear.")
    }

    func testGlassKeyboards() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-keys-fixture"]
        for (width, theme, light) in [(466, "liquidGlass", false), (466, "frostedGlass", true),
                                      (669, "liquidGlass", true), (951, "frostedGlass", false),
                                      (951, "liquidGlass", false)] {
            app.launchEnvironment = ["CX_WIDTH": String(width), "CX_THEME": theme, "CX_LIGHT": light ? "1" : "0",
                                     "CX_LANDSCAPE": width == 951 && theme == "frostedGlass" ? "1" : "0"]
            app.launch()
            let keys = app.descendants(matching: .any)["cx.theme.preview"].firstMatch
            XCTAssertTrue(keys.waitForExistence(timeout: 8))
            XCTAssertGreaterThan(keys.frame.height, 75)
            recordGIFScreen(app, "\(theme)-\(width)")
            app.terminate()
        }
    }

    func testKeyboardThemePicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-tools-fixture"]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons["cx.layout"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let menu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cx.theme.")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        for (name, id) in [("Liquid Glass", "liquidGlass"), ("Frosted Glass", "frostedGlass"), ("Automatic", "automatic")] {
            menu.tap()
            let option = app.buttons[name].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 4))
            option.tap()
            XCTAssertTrue(app.buttons["cx.theme." + id].firstMatch.waitForExistence(timeout: 4))
            if id != "automatic" { recordGIFScreen(app, "Theme-\(name)") }
        }
    }

    func testTools() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--cx-tools-fixture"]
        for (identifier, title) in [("layout", "Layout"), ("gifSettings", "GIF search"), ("library", "Library"), ("writing", "Writing"), ("sync", "iCloud sync")] {
            app.launch()
            let row = app.buttons["cx." + identifier]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            if identifier == "layout" { recordGIFScreen(app, "Hub") }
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
