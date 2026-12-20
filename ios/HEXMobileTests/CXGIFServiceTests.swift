import XCTest
@testable import HEX

final class CXGIFServiceTests: XCTestCase {
    private let key = "TESTKEY123"
    private let customer = "5429ce1c-3412-4953-9a86-9af8d7f9117b"

    // MARK: Fixtures (shapes from the official docs, values invented)

    private func giphyGIF(id: String = "abc123", host: String = "media1.giphy.com",
                          originalSize: String = "2500000", user: String? = "Cat Studio") -> String {
        let userJSON = user.map { #","user":{"display_name":"\#($0)","username":"catstudio"}"# } ?? ""
        return #"""
        {"type":"gif","id":"\#(id)","url":"https://giphy.com/gifs/cat-\#(id)","title":"  Happy\n Cat GIF ","username":"catstudio"\#(userJSON),
         "images":{"fixed_width_downsampled":{"url":"https://\#(host)/media/v1.x/\#(id)/200w_d.gif?cid=1&rid=200w_d.gif&ct=g","width":"200","height":"150","size":"90000"},
                   "fixed_width":{"url":"https://\#(host)/media/v1.x/\#(id)/200w.gif?cid=1&ct=g","width":"200","height":"150","size":"300000"},
                   "original":{"url":"https://\#(host)/media/v1.x/\#(id)/giphy.gif?cid=1&ct=g","width":"480","height":"360","size":"\#(originalSize)","frames":"30"},
                   "downsized":{"url":"https://\#(host)/media/v1.x/\#(id)/giphy-downsized.gif?cid=1&ct=g","width":"400","height":"300","size":"1500000"},
                   "downsized_small":{"mp4":"https://\#(host)/x.mp4","mp4_size":"1"},
                   "hd":42},
         "analytics":{"onsent":{"url":"https://giphy-analytics.giphy.com/v2/pingback_simple?analytics_response_payload=e%3DZXZlbnRf&action_type=SENT"}}}
        """#
    }

    private func giphyList(_ gifs: [String], status: Int = 200) -> Data {
        Data(#"{"data":[\#(gifs.joined(separator: ","))],"pagination":{"offset":0,"count":\#(gifs.count)},"meta":{"status":\#(status),"msg":"OK"}}"#.utf8)
    }

    private func klipyItem(slug: String = "happy-cat-7", type: String = "gif", host: String = "static.klipy.com",
                           hdSize: Int = 2_600_000, formats: [String] = ["gif", "webp"]) -> String {
        func rendition(_ size: String, _ bytes: Int, _ side: Int) -> String {
            let parts = formats.map { #""\#($0)":{"url":"https://\#(host)/ii/aa/\#(size)/\#(slug).\#($0)","width":\#(side),"height":\#(side),"size":\#(bytes)}"# }
            return #""\#(size)":{\#(parts.joined(separator: ","))}"#
        }
        return #"{"id":6914457558367152,"slug":"\#(slug)","title":"Happy Cat","type":"\#(type)","tags":"","blur_preview":"data:image/jpeg;base64,AA==","file":{\#(rendition("hd", hdSize, 498)),\#(rendition("md", 1_400_000, 400)),\#(rendition("sm", 200_000, 220)),\#(rendition("xs", 60_000, 100))}}"#
    }

    private func klipyList(_ items: [String], result: Bool = true) -> Data {
        Data(#"{"result":\#(result),"data":{"data":[\#(items.joined(separator: ","))],"current_page":1,"per_page":18,"has_next":true}}"#.utf8)
    }

    // MARK: Parsing

    func testGiphyPicksBoundedRenditionsAndCredit() throws {
        let item = try XCTUnwrap(CXGIFService.giphyItems(giphyList([giphyGIF()]), kind: .gif).first)
        XCTAssertEqual(item.id, "abc123")
        XCTAssertEqual(item.provider, .giphy)
        XCTAssertEqual(item.title, "Happy Cat GIF")
        XCTAssertEqual(item.credit, "Cat Studio on GIPHY")
        XCTAssertEqual(item.source.absoluteString, "https://giphy.com/gifs/cat-abc123")
        // Media URLs keep their query strings untouched.
        XCTAssertEqual(item.preview.absoluteString, "https://media1.giphy.com/media/v1.x/abc123/200w_d.gif?cid=1&rid=200w_d.gif&ct=g")
        XCTAssertTrue(item.original.absoluteString.hasSuffix("/giphy.gif?cid=1&ct=g"))

        // An original over the pane's byte cap falls back to `downsized`.
        let big = try XCTUnwrap(CXGIFService.giphyItems(giphyList([giphyGIF(originalSize: "9000000")]), kind: .sticker).first)
        XCTAssertTrue(big.original.absoluteString.contains("giphy-downsized.gif"))
        XCTAssertEqual(big.kind, .sticker)

        let anonymous = try XCTUnwrap(CXGIFService.giphyItems(giphyList([giphyGIF(user: nil)]), kind: .gif).first)
        XCTAssertEqual(anonymous.credit, "catstudio on GIPHY")
    }

    func testGiphyRejectsForeignHostsBadIDsAndMalformedItems() throws {
        let page = giphyList([giphyGIF(id: "evil1", host: "giphy.com.example.org"),
                              giphyGIF(id: "../x"),
                              #"{"id":5}"#, #""junk""#,
                              giphyGIF(id: "good1")])
        XCTAssertEqual(try CXGIFService.giphyItems(page, kind: .gif).map(\.id), ["good1"])
        XCTAssertThrowsError(try CXGIFService.giphyItems(giphyList([giphyGIF()], status: 429), kind: .gif))
        XCTAssertThrowsError(try CXGIFService.giphyItems(Data("<html>".utf8), kind: .gif))
        XCTAssertThrowsError(try CXGIFService.giphyItems(Data(#"{"data":{}}"#.utf8), kind: .gif))
    }

    func testKlipyPicksGIFAndSkipsAdsAndForeignHosts() throws {
        let page = klipyList([klipyItem(slug: "ad-1", type: "ad"),
                              klipyItem(slug: "evil", host: "static.klipy.com.evil.net"),
                              klipyItem(slug: "no gif", formats: ["webp"]),
                              #"{"slug":7}"#,
                              klipyItem()])
        let items = try CXGIFService.klipyItems(page, kind: .gif)
        XCTAssertEqual(items.map(\.id), ["happy-cat-7"])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.preview.absoluteString, "https://static.klipy.com/ii/aa/sm/happy-cat-7.gif")
        XCTAssertEqual(item.original.absoluteString, "https://static.klipy.com/ii/aa/hd/happy-cat-7.gif")
        XCTAssertEqual(item.source.absoluteString, "https://klipy.com/gifs/happy-cat-7")
        XCTAssertEqual(item.credit, "KLIPY")

        let capped = try XCTUnwrap(CXGIFService.klipyItems(klipyList([klipyItem(hdSize: 5_000_000)]), kind: .sticker).first)
        XCTAssertEqual(capped.original.absoluteString, "https://static.klipy.com/ii/aa/md/happy-cat-7.gif")
        XCTAssertThrowsError(try CXGIFService.klipyItems(klipyList([], result: false), kind: .gif))
        XCTAssertThrowsError(try CXGIFService.klipyItems(Data(#"{"result":true}"#.utf8), kind: .gif))
    }

    func testKlipyMemesUseStaticPNG() throws {
        let page = klipyList([klipyItem(slug: "3-am-meme", type: "static-meme", formats: ["png", "webp"])])
        let item = try XCTUnwrap(CXGIFService.klipyItems(page, kind: .meme).first)
        XCTAssertEqual(item.original.pathExtension, "png")
        XCTAssertEqual(item.source.absoluteString, "https://klipy.com/memes/3-am-meme")
    }

    func testSuggestionShapes() throws {
        XCTAssertEqual(try CXGIFService.suggestionTerms(Data(#"{"data":["cats","Cats"," dogs  run ",""],"meta":{"status":200}}"#.utf8)),
                       ["cats", "dogs run"])
        XCTAssertEqual(try CXGIFService.suggestionTerms(Data(#"{"data":[{"name":"cat"},{"name":"cat dance"}]}"#.utf8)),
                       ["cat", "cat dance"])
        XCTAssertEqual(try CXGIFService.suggestionTerms(Data(#"{"result":true,"data":[]}"#.utf8)), [])
        XCTAssertThrowsError(try CXGIFService.suggestionTerms(Data("[]".utf8)))
    }

    // MARK: Requests

    func testGiphyRequestsEncodeExactlyOnceAndPage() throws {
        let search = try XCTUnwrap(CXGIFService.fetchRequest(provider: .giphy, kind: .gif, query: " a+b & c/é ",
                                                             page: 2, key: key)).url!
        XCTAssertEqual(search.host, "api.giphy.com")
        XCTAssertEqual(search.path, "/v1/gifs/search")
        let query = search.query ?? ""
        XCTAssertTrue(query.contains("q=a%2Bb%20%26%20c%2F%C3%A9&"), query)
        XCTAssertTrue(query.contains("limit=\(CXGIFService.perPage)"))
        XCTAssertTrue(query.contains("offset=\(CXGIFService.perPage)"))
        XCTAssertTrue(query.contains("rating=pg-13"))
        XCTAssertFalse(query.contains("customer_id"))

        let trending = try XCTUnwrap(CXGIFService.fetchRequest(provider: .giphy, kind: .sticker, query: "  ", page: 1, key: key)).url!
        XCTAssertEqual(trending.path, "/v1/stickers/trending")
        XCTAssertTrue(trending.query!.contains("offset=0"))
        XCTAssertNil(try CXGIFService.fetchRequest(provider: .giphy, kind: .gif, query: "", page: 40, key: key))
        XCTAssertNotNil(try CXGIFService.fetchRequest(provider: .giphy, kind: .gif, query: "cat", page: 40, key: key))
    }

    func testKlipyRequests() throws {
        let search = try XCTUnwrap(CXGIFService.fetchRequest(provider: .klipy, kind: .meme, query: "cat", page: 3, key: key)).url!
        XCTAssertEqual(search.host, "api.klipy.com")
        XCTAssertEqual(search.path, "/api/v1/\(key)/static-memes/search")
        XCTAssertTrue(search.query!.hasPrefix("q=cat&page=3&per_page=\(CXGIFService.perPage)"))
        XCTAssertFalse(search.query!.contains("format_filter"))
        let stickers = try XCTUnwrap(CXGIFService.fetchRequest(provider: .klipy, kind: .sticker, query: "", page: 1, key: key)).url!
        XCTAssertEqual(stickers.path, "/api/v1/\(key)/stickers/trending")
        XCTAssertTrue(stickers.query!.contains("format_filter=gif"))
    }

    func testUnsupportedAndInvalidInputsThrowBeforeNetwork() async {
        let recorder = Recorder(Data())
        for (provider, kind, key) in [(CXGIFProvider.commons, CXGIFKind.gif, self.key), (.giphy, .meme, self.key),
                                      (.klipy, .gif, "bad/key"), (.giphy, .gif, ""), (.klipy, .gif, "a?b")] {
            do {
                _ = try await CXGIFService.fetch(provider: provider, kind: kind, query: "x", page: 1, key: key,
                                                 transport: recorder.transport)
                XCTFail("\(provider) \(kind) passed")
            } catch {
                XCTAssertNotNil(error as? CXGIFService.Failure)
            }
        }
        do {
            _ = try await CXGIFService.suggestions(provider: .commons, query: "x", key: key, transport: recorder.transport)
            XCTFail("Commons suggestions passed")
        } catch {}
        XCTAssertTrue(recorder.requests.isEmpty)
    }

    func testHTTPFailuresMapWithoutLeakingTheKey() async {
        for (status, expected) in [(401, CXGIFService.Failure.unauthorized), (429, .rateLimited), (500, .badResponse)] {
            let recorder = Recorder(Data(), status: status)
            do {
                _ = try await CXGIFService.fetch(provider: .giphy, kind: .gif, query: "", page: 1, key: key,
                                                 transport: recorder.transport)
                XCTFail("\(status) passed")
            } catch {
                XCTAssertEqual(error as? CXGIFService.Failure, expected)
            }
        }
        let offline = Recorder(Data(), error: URLError(.notConnectedToInternet,
                                                     userInfo: [NSURLErrorFailingURLStringErrorKey: "https://x?api_key=\(key)"]))
        do {
            _ = try await CXGIFService.fetch(provider: .klipy, kind: .gif, query: "", page: 1, key: key, transport: offline.transport)
            XCTFail("Offline passed")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            XCTAssertFalse(String(describing: error).contains(key))
        }
    }

    func testKlipySavedPicksSurviveSearchSuffixAndCanonicalLookup() async throws {
        let tagged = "happy-cat-7--kABcD1234"
        let page = try CXGIFService.klipyItems(klipyList([klipyItem(slug: tagged)]), kind: .gif)
        XCTAssertEqual(page.first?.id, "happy-cat-7")
        let suite = "CXGIFServiceTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([tagged, "happy-cat-7"], forKey: "cx.gif.ids.klipy.gif.favorites")
        let prefs = CXGIFPreferences(defaults: defaults)
        XCTAssertEqual(prefs.ids(.klipy, .gif, .favorites), ["happy-cat-7"])
        XCTAssertTrue(prefs.mark(try XCTUnwrap(page.first), in: .favorites).isEmpty)
        let lookup = Recorder(klipyList([klipyItem(slug: "two--kitten"), klipyItem()]))
        let saved = try await CXGIFService.resolve(provider: .klipy, kind: .gif,
            ids: [tagged, "two--kitten", "happy-cat-7"], key: key, transport: lookup.transport)
        XCTAssertEqual(saved.map(\.id), ["happy-cat-7", "two--kitten"])
    }

    func testResolveKeepsCallerOrderAndDropsInvalidIDs() async throws {
        let recorder = Recorder(giphyList([giphyGIF(id: "bbb"), giphyGIF(id: "aaa")]))
        let items = try await CXGIFService.resolve(provider: .giphy, kind: .gif, ids: ["aaa", "../x", "bbb", "aaa", "zzz"],
                                                   key: key, transport: recorder.transport)
        XCTAssertEqual(items.map(\.id), ["aaa", "bbb"])
        let url = try XCTUnwrap(recorder.requests.first?.url)
        XCTAssertEqual(url.path, "/v1/gifs")
        XCTAssertTrue(url.query!.hasSuffix("ids=aaa,bbb,zzz"))

        let klipy = Recorder(klipyList([klipyItem(slug: "two", formats: ["gif"]), klipyItem(slug: "one", formats: ["gif"])]))
        let resolved = try await CXGIFService.resolve(provider: .klipy, kind: .meme, ids: ["one", "two"], key: key,
                                                      transport: klipy.transport)
        XCTAssertTrue(resolved.isEmpty, "GIF-only files are not memes")
        XCTAssertEqual(klipy.requests.first?.url?.path, "/api/v1/\(key)/static-memes/items")
        let none = try await CXGIFService.resolve(provider: .klipy, kind: .gif, ids: ["bad id"], key: key, transport: klipy.transport)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(klipy.requests.count, 1)
    }

    func testGiphyCopyDoesNotReportASend() async throws {
        let item = try XCTUnwrap(CXGIFService.giphyItems(giphyList([giphyGIF()]), kind: .gif).first)
        let recorder = Recorder(Data())
        await CXGIFService.shared(item, key: key, query: "cat", customerID: customer, transport: recorder.transport)
        XCTAssertTrue(recorder.requests.isEmpty)
    }

    func testKlipySharePostsSlugCustomerAndQuery() async throws {
        let item = try XCTUnwrap(CXGIFService.klipyItems(klipyList([klipyItem()]), kind: .sticker).first)
        let recorder = Recorder(Data(#"{"result":true}"#.utf8))
        await CXGIFService.shared(item, key: key, query: " cat ", customerID: customer, transport: recorder.transport)
        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://api.klipy.com/api/v1/\(key)/stickers/share/happy-cat-7")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
        XCTAssertEqual(body, ["customer_id": customer, "q": "cat"])

        let commons = CXGIFItem(id: "x", provider: .commons, kind: .gif, title: "", preview: item.preview,
                                original: item.original, source: item.source, credit: "")
        await CXGIFService.shared(commons, key: key, query: nil, customerID: customer, transport: recorder.transport)
        XCTAssertEqual(recorder.requests.count, 1)
    }

    func testSuggestionEndpoints() async throws {
        let recorder = Recorder(Data(#"{"result":true,"data":["cat"]}"#.utf8))
        _ = try await CXGIFService.suggestions(provider: .giphy, query: "", key: key, transport: recorder.transport)
        _ = try await CXGIFService.suggestions(provider: .giphy, query: "ca t", key: key, transport: recorder.transport)
        _ = try await CXGIFService.suggestions(provider: .klipy, query: "a/b", key: key, transport: recorder.transport)
        let empty = try await CXGIFService.suggestions(provider: .klipy, query: " ", key: key, transport: recorder.transport)
        XCTAssertTrue(empty.isEmpty)
        let urls = recorder.requests.compactMap(\.url)
        XCTAssertEqual(urls.map(\.path), ["/v1/trending/searches", "/v1/gifs/search/tags", "/api/v1/\(key)/autocomplete/a/b"])
        XCTAssertTrue(urls[1].query!.contains("q=ca%20t"))
        XCTAssertTrue(urls[2].absoluteString.contains("/autocomplete/a%2Fb?limit=8"))
    }
}

/// Records requests and answers each with one canned response.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var log = [URLRequest]()
    private let data: Data
    private let status: Int
    private let error: URLError?

    init(_ data: Data, status: Int = 200, error: URLError? = nil) {
        self.data = data
        self.status = status
        self.error = error
    }

    var requests: [URLRequest] { lock.withLock { log } }

    var transport: CXGIFService.Transport {
        { [self] request in
            lock.withLock { log.append(request) }
            if let error { throw error }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (data, response)
        }
    }
}
