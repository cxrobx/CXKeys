import ImageIO
import XCTest
@testable import HEX

final class CXGIFTests: XCTestCase {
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

extension CXGIFTests {
    @MainActor
    func testPreviewAdvancesWithOriginalTimingAndLoops() async throws {
        let data = CXGIFSample.data()
        let decoder = try await CXGIFDecoder(data: data)
        let first = try await decoder.next()
        let second = try await decoder.next()
        let loop = try await decoder.next()
        XCTAssertEqual(first.delay, 0.32, accuracy: 0.001)
        XCTAssertEqual(second.delay, 0.52, accuracy: 0.001)
        XCTAssertEqual(loop.delay, first.delay)
        XCTAssertLessThanOrEqual(first.image.width, CXGIFDecoder.maxPixels)
        XCTAssertLessThanOrEqual(first.image.height, CXGIFDecoder.maxPixels)
        let a = try XCTUnwrap(first.image.dataProvider?.data) as Data
        let b = try XCTUnwrap(second.image.dataProvider?.data) as Data
        let c = try XCTUnwrap(loop.image.dataProvider?.data) as Data
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, c)
    }

    @MainActor
    func testInvalidPreviewsAreRejected() async {
        for bytes in [Data("GIF8".utf8), CXGIFSample.data(frames: 1), CXGIFSample.data(size: 1601),
                      Data(repeating: 0, count: CXGIFDecoder.maxBytes + 1)] {
            do {
                _ = try await CXGIFDecoder(data: bytes)
                XCTFail("Invalid image passed")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .cannotDecodeContentData)
            }
        }
    }

    @MainActor
    func testLargePreviewBuffersStayBoundedOnWideStrip() async throws {
        let data = CXGIFSample.data(size: 640, frames: 24)
        var cards = [CXGIFDecoder]()
        for _ in 0..<18 { cards.append(try await CXGIFDecoder(data: data)) }
        XCTAssertGreaterThan(cards[0].bufferedBytes, 0)
        XCTAssertLessThanOrEqual(cards.reduce(0) { $0 + $1.bufferedBytes }, 18 * 1024 * 1024)
        let paused = try await CXGIFDecoder(data: data, playing: false)
        XCTAssertEqual(paused.bufferedBytes, 0)
        var images = [CGImage]()
        for _ in 0..<48 {
            images.removeAll(keepingCapacity: true)
            for decoder in cards {
                let frame = try await decoder.next()
                images.append(frame.image)
            }
            let bytes = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
            XCTAssertLessThanOrEqual(bytes, 2 * 1024 * 1024)
        }
    }
}

extension CXGIFTests {
    func testGIFPreferencesSeparateSourcesFormatsAndCollections() {
        let name = "cx.test." + UUID().uuidString
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let store = CXGIFPreferences(defaults: suite)
        XCTAssertEqual(store.preferred, .giphy)
        XCTAssertEqual(store.effective { _ in false }, .commons)
        XCTAssertEqual(store.effective { $0 == .klipy }, .klipy)
        XCTAssertFalse(store.onlineSuggestions)
        XCTAssertFalse(CXPersonalBridge.isPreference("cx.gif.ids.giphy.gif.recent"))
        XCTAssertTrue(CXPersonalBridge.isPreference("cx.gif.provider"))
        let url = URL(string: "https://example.com/unused.gif")!
        let item = CXGIFItem(id: "first", provider: .giphy, kind: .gif, title: "example", preview: url,
                             original: url, source: url, credit: "")
        XCTAssertEqual(store.mark(item, in: .favorites), ["first"])
        XCTAssertTrue(store.ids(.klipy, .gif, .favorites).isEmpty)
        XCTAssertTrue(store.ids(.giphy, .sticker, .favorites).isEmpty)
        XCTAssertEqual(store.mark(item, in: .recent), ["first"])
        XCTAssertEqual(store.mark(item, in: .recent), ["first"])
        store.rememberRecent = false
        XCTAssertTrue(store.mark(item, in: .recent).isEmpty)
        XCTAssertEqual(store.ids(.giphy, .gif, .favorites), ["first"])
        XCTAssertTrue(store.mark(item, in: .favorites).isEmpty)
    }
}
