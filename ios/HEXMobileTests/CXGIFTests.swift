import XCTest
@testable import HEX

final class CXGIFTests: XCTestCase {
    #if CX_PERSONAL
    func testPersonalProfileUsesSystemSpeech() {
        XCTAssertFalse(KeyboardParakeetSettings().isEnabled)
        XCTAssertEqual(KeyboardParakeetPlan.current(), .off)
    }
    #endif

    func testOnlySettingsGoIntoPersonalSnapshot() {
        for key in ["cx.snippets", "cx.links", "cx.commands", "cx.writing.provider", "cxlayout.toolbarEnabled", "customVocabulary.terms"] {
            XCTAssertTrue(CXPersonalBridge.isPreference(key))
        }
        for key in ["keyboard.snapshot", "keyboard.heldDictation", "cx.clips", "cx.sync.shadow.clips", "keyboard.command"] {
            XCTAssertFalse(CXPersonalBridge.isPreference(key))
        }
    }

    func testAnimatedOnlyAndHostRestrictions() throws {
        let fixture = #"{"query":{"pages":[{"title":"File:Cat.gif","imageinfo":[{"url":"https://upload.wikimedia.org/cat.gif","descriptionurl":"https://commons.wikimedia.org/wiki/File:Cat.gif","size":11000,"width":120,"height":90,"mime":"image/gif","duration":3.0}]}]}}"#
        XCTAssertEqual(try CXGIFSearch.results(Data(fixture.utf8)).first?.title, "Cat.gif")
        for (from, to) in [("upload.wikimedia.org","example.org"), ("11000","10000000"), ("3.0","0")] {
            XCTAssertTrue(try CXGIFSearch.results(Data(fixture.replacingOccurrences(of: from, with: to).utf8)).isEmpty)
        }
        XCTAssertThrowsError(try CXGIFSearch.results(Data(#"{"error":{"code":"busy"}}"#.utf8)))
    }
}
