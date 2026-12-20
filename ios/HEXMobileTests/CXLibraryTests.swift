import XCTest
@testable import HEX

/// CXKeys library: storage shape (Mac sync contract), filters, variables, expansion.
final class CXLibraryTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: CXLibraryStore!

    override func setUp() {
        suiteName = "cx.library.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = CXLibraryStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testStoredJSONHasExactlyTheSyncFields() throws {
        store.saveSnippets([CXSnippet(trigger: ";a", body: "A", folder: "Work")])
        store.saveLinks([CXLink(title: "Hex", url: "https://hex.example")])
        store.saveClips([CXClip(text: "hi")])
        func keys(_ key: String) throws -> Set<String> {
            let data = try XCTUnwrap(defaults.data(forKey: key))
            let array = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            return Set(array[0].keys)
        }
        XCTAssertEqual(try keys("cx.snippets"), ["id", "trigger", "body", "folder"])
        XCTAssertEqual(try keys("cx.links"), ["id", "title", "url"])
        XCTAssertEqual(try keys("cx.clips"), ["id", "text"])
    }

    func testDecodesMacJSONSkippingBadEntriesAndExtraFields() {
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","trigger":";x","body":"X","folder":"F","extra":1},
         {"trigger":"missing id"},
         {"id":"\(UUID().uuidString)","trigger":";y","body":"Y"}]
        """
        defaults.set(Data(json.utf8), forKey: "cx.snippets")
        let loaded = store.snippets()
        XCTAssertEqual(loaded.map(\.trigger), [";x", ";y"])
        XCTAssertEqual(loaded[0].id, id)
        XCTAssertEqual(loaded[1].folder, "")
    }

    func testNonObjectGarbageDoesNotHang() {
        defaults.set(Data(#"[1, "a"]"#.utf8), forKey: "cx.links")
        XCTAssertEqual(store.links(), [])
    }

    func testClipsAreExplicitDedupedDeletableAndClearable() {
        store.addClip("one")
        store.addClip("two")
        store.addClip("one")
        XCTAssertEqual(store.clips().map(\.text), ["one", "two"])
        store.addClip("   ")
        XCTAssertEqual(store.clips().count, 2)
        let two = store.clips()[1].id
        XCTAssertEqual(store.deleteClip(id: two).map(\.text), ["one"])
        store.clearClips()
        XCTAssertEqual(store.clips(), [])
        XCTAssertNil(defaults.data(forKey: "cx.clips"))
    }

    func testClipHistoryIsCapped() {
        for index in 0..<(CXLibraryStore.clipLimit + 5) { store.addClip("c\(index)") }
        XCTAssertEqual(store.clips().count, CXLibraryStore.clipLimit)
        XCTAssertEqual(store.clips().first?.text, "c\(CXLibraryStore.clipLimit + 4)")
    }

    func testFoldersAndSearch() {
        let snippets = [
            CXSnippet(trigger: ";addr", body: "1 Main St", folder: "Personal"),
            CXSnippet(trigger: ";sig", body: "Best, Chris", folder: "Work"),
            CXSnippet(trigger: ";hi", body: "Hello", folder: ""),
            CXSnippet(trigger: ";wk", body: "Work phone", folder: "Work"),
        ]
        XCTAssertEqual(CXLibraryFilter.folders(snippets), ["Personal", "Work"])
        XCTAssertEqual(CXLibraryFilter.snippets(snippets, folder: "Work", query: "").count, 2)
        XCTAssertEqual(CXLibraryFilter.snippets(snippets, folder: nil, query: "main").map(\.trigger), [";addr"])
        XCTAssertEqual(CXLibraryFilter.snippets(snippets, folder: nil, query: "work").count, 2)
        let links = [CXLink(title: "Docs", url: "https://docs.example"), CXLink(title: "Mail", url: "mailto:a@b.c")]
        XCTAssertEqual(CXLibraryFilter.links(links, query: "mail").map(\.title), ["Mail"])
        XCTAssertNotNil(links[1].openableURL)
        XCTAssertNil(CXLink(title: "", url: "not a url").openableURL)
    }

    func testVariables() {
        let now = Date(timeIntervalSince1970: 0)
        let utc = TimeZone(identifier: "UTC")!
        let posix = Locale(identifier: "en_US_POSIX")
        let out = CXLibraryVariables.render(
            "{date:yyyy-MM-dd} | {clipboard} | {nope} | {unclosed",
            now: now, locale: posix, timeZone: utc, clipboard: { "clip" }
        )
        XCTAssertEqual(out, "1970-01-01 | clip | {nope} | {unclosed")
        XCTAssertEqual(CXLibraryVariables.render("[{clipboard}]", clipboard: { nil }), "[]")
        XCTAssertFalse(CXLibraryVariables.render("{date}", clipboard: { nil }).contains("{"))
        XCTAssertEqual(CXLibraryVariables.render("plain", clipboard: { XCTFail("not read"); return nil }), "plain")
    }

    func testExpansionMatchesWholeTriggerBeforeSpace() {
        let snippets = [
            CXSnippet(trigger: ";a", body: "short"),
            CXSnippet(trigger: ";addr", body: "1 Main St"),
            CXSnippet(trigger: "bad trigger", body: "never"),
        ]
        let identity: (String) -> String = { $0 }
        XCTAssertEqual(
            CXExpansionMatcher.edit(before: "send to ;addr ", snippets: snippets, render: identity),
            CXExpansionEdit(deleteCount: 6, insertion: "1 Main St ")
        )
        XCTAssertEqual(
            CXExpansionMatcher.edit(before: ";a ", snippets: snippets, render: identity),
            CXExpansionEdit(deleteCount: 3, insertion: "short ")
        )
        XCTAssertNil(CXExpansionMatcher.edit(before: "x;a ", snippets: snippets, render: identity))
        XCTAssertNil(CXExpansionMatcher.edit(before: ";a", snippets: snippets, render: identity))
        XCTAssertNil(CXExpansionMatcher.edit(before: "bad trigger ", snippets: snippets, render: identity))
        XCTAssertNil(CXExpansionMatcher.edit(before: nil, snippets: snippets, render: identity))
    }
}
