import XCTest
@testable import HEX

/// Library panel helpers: local pins, inline-creation drafts, monogram favicons.
final class CXLibraryPanelTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: CXLibraryStore!

    override func setUp() {
        suiteName = "cx.library.panel.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = CXLibraryStore(defaults: defaults)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suiteName) }

    func testPinsAreLocalAndOutsideTheSyncedClipShape() throws {
        let clips = store.addClip("a")
        let pins = CXLibraryPins(store: store)
        pins.toggle(clips[0].id)
        XCTAssertTrue(pins.isPinned(clips[0].id))
        XCTAssertTrue(pins.isPinned(store.addClip("a")[0].id))
        let data = try XCTUnwrap(defaults.data(forKey: CXLibraryStore.clipsKey))
        let array = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(Set(array[0].keys), ["id", "text"])
        pins.toggle(clips[0].id)
        XCTAssertFalse(pins.isPinned(clips[0].id))
    }

    func testPinnedClipsSortFirstAndPruneDropsDeleted() {
        store.addClip("old")
        let clips = store.addClip("new")
        let pins = CXLibraryPins(store: store)
        let old = clips[1]
        pins.toggle(old.id)
        XCTAssertEqual(CXLibraryPins.ordered(clips, pinned: pins.ids()).map(\.text), ["old", "new"])
        let remaining = store.deleteClip(id: old.id)
        XCTAssertTrue(pins.prune(keeping: remaining).isEmpty)
    }

    func testClearRemovesPins() {
        let clips = store.addClip("x")
        let pins = CXLibraryPins(store: store)
        pins.toggle(clips[0].id)
        store.clearClips()
        XCTAssertTrue(pins.ids().isEmpty)
    }

    func testLinkURLNormalization() {
        XCTAssertEqual(CXLibraryDraft.linkURL(" github.com/cx "), "https://github.com/cx")
        XCTAssertEqual(CXLibraryDraft.linkURL("https://a.b/c"), "https://a.b/c")
        XCTAssertEqual(CXLibraryDraft.linkURL("mailto:me@x.io"), "mailto:me@x.io")
        XCTAssertNil(CXLibraryDraft.linkURL("not a link"))
        XCTAssertNil(CXLibraryDraft.linkURL("plain"))
        XCTAssertNil(CXLibraryDraft.linkURL(""))
    }

    func testWebsiteIconRequestUsesOnlyTheHost() {
        XCTAssertEqual(CXSiteIcon.address("http://example.com/private?id=42#home")?.absoluteString,
                       "https://example.com/favicon.ico")
        XCTAssertNil(CXSiteIcon.address("https://user@example.com"))
        XCTAssertNil(CXSiteIcon.address("mailto:a@example.com"))
        XCTAssertNil(CXSiteIcon.address("file:///test.png"))
    }

    func testDomainTitleAndMonogram() {
        XCTAssertEqual(CXLibraryDraft.domain("https://www.github.com/x"), "github.com")
        XCTAssertEqual(CXLibraryDraft.linkTitle("https://github.com"), "Github")
        XCTAssertEqual(CXLibraryDraft.monogram(CXLink(title: "", url: "https://zed.dev")), "Z")
        XCTAssertEqual(CXLibraryDraft.monogram(CXLink(title: "my site", url: "https://a.io")), "M")
        XCTAssertEqual(CXLibraryDraft.hue("https://www.a.io"), CXLibraryDraft.hue("https://a.io/b"))
    }

    func testTriggerSuggestionAvoidsCollisions() {
        let existing = [CXSnippet(trigger: ";thanks", body: "x")]
        XCTAssertEqual(CXLibraryDraft.trigger(for: "Thanks so much!", existing: []), ";thanks")
        XCTAssertEqual(CXLibraryDraft.trigger(for: "Thanks so much!", existing: existing), ";thanks2")
        XCTAssertEqual(CXLibraryDraft.trigger(for: "!!!", existing: []), ";snip")
        XCTAssertNil(CXLibraryDraft.cleanTrigger("a b"))
        XCTAssertEqual(CXLibraryDraft.cleanTrigger(" ;ok "), ";ok")
    }
}
