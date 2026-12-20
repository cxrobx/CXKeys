import Foundation

/// GIPHY and KLIPY adapters. Wikimedia Commons stays in `CXGIFSearch`.
///
/// Both providers' terms (checked 2026-12-20):
/// - Requests and media loads go straight from the device. No proxy, no response or
///   media cache, and media URLs are used exactly as returned (query strings included).
/// - Search and trending results keep the provider's order and stay in their own grid.
///   Only items this code cannot render or validate are dropped.
/// - GIPHY: show "Powered By GIPHY" wherever results appear. KLIPY: the search field's
///   placeholder must read "Search KLIPY".
/// - Copies are not actual sends. Skip optional GIPHY analytics.
///
/// Errors never carry the key or the query, and nothing here logs.
enum CXGIFService {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum Failure: Error, Equatable, Sendable {
        case unsupported, invalidKey, unauthorized, rateLimited, badResponse
    }

    static let perPage = 18
    static let maxResponseBytes = 4_000_000
    static let maxSourceSide = 4096

    // MARK: Public entry points

    static func fetch(provider: CXGIFProvider, kind: CXGIFKind, query: String, page: Int,
                      key: String) async throws -> [CXGIFItem] {
        try await fetch(provider: provider, kind: kind, query: query, page: page, key: key, transport: live)
    }

    static func resolve(provider: CXGIFProvider, kind: CXGIFKind, ids: [String],
                        key: String) async throws -> [CXGIFItem] {
        try await resolve(provider: provider, kind: kind, ids: ids, key: key, transport: live)
    }

    /// KLIPY share event. `query` is the search that led to the pick, or nil
    /// from trending, favorites and recents (KLIPY wants it for search shares).
    static func shared(_ item: CXGIFItem, key: String, query: String? = nil) async {
        await shared(item, key: key, query: query, customerID: customerID, transport: live)
    }

    static func suggestions(provider: CXGIFProvider, query: String, key: String) async throws -> [String] {
        try await suggestions(provider: provider, query: query, key: key, transport: live)
    }

    // MARK: Testable cores

    static func fetch(provider: CXGIFProvider, kind: CXGIFKind, query: String, page: Int,
                      key: String, transport: Transport) async throws -> [CXGIFItem] {
        guard let request = try fetchRequest(provider: provider, kind: kind, query: query,
                                             page: page, key: key) else { return [] }
        let data = try await send(request, transport)
        return try provider == .giphy ? giphyItems(data, kind: kind) : klipyItems(data, kind: kind)
    }

    static func resolve(provider: CXGIFProvider, kind: CXGIFKind, ids: [String], key: String,
                        transport: Transport) async throws -> [CXGIFItem] {
        let key = try validKey(key)
        let section = try endpoint(provider, kind)
        var seen = Set<String>()
        let wanted = ids.compactMap { id -> String? in
            guard isValidID(id, provider) else { return nil }
            let stable = provider == .klipy ? canonicalSlug(id) : id
            return seen.insert(stable).inserted ? stable : nil
        }
        guard !wanted.isEmpty else { return [] }
        var found = [String: CXGIFItem]()
        let chunk = provider == .giphy ? 100 : 50
        for start in stride(from: 0, to: wanted.count, by: chunk) {
            let batch = wanted[start..<min(start + chunk, wanted.count)].joined(separator: ",")
            // IDs are validated to [A-Za-z0-9_-], so the commas stay literal.
            let url = provider == .giphy
                ? "https://api.giphy.com/v1/gifs?api_key=\(key)&ids=\(batch)"
                : "https://api.klipy.com/api/v1/\(key)/\(section)/items?slugs=\(batch)"
            let data = try await send(try request(url), transport)
            let items = try provider == .giphy ? giphyItems(data, kind: kind) : klipyItems(data, kind: kind)
            for item in items { found[item.id] = item }
        }
        // By-ID lookups return the caller's order (favorites/recents), not the provider's.
        return wanted.compactMap { found[$0] }
    }

    static func shared(_ item: CXGIFItem, key: String, query: String?, customerID: String,
                       transport: Transport) async {
        guard item.provider == .klipy, let key = try? validKey(key),
              isValidID(item.id, .klipy), let section = try? endpoint(.klipy, item.kind),
              var share = try? request("https://api.klipy.com/api/v1/\(key)/\(section)/share/\(item.id)")
        else { return }
        share.httpMethod = "POST"
        share.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let term = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        share.httpBody = try? JSONSerialization.data(
            withJSONObject: ["customer_id": customerID, "q": String(term.prefix(100))],
            options: [.sortedKeys])
        _ = try? await transport(share)
    }

    static func suggestions(provider: CXGIFProvider, query: String, key: String,
                            transport: Transport) async throws -> [String] {
        guard provider != .commons else { throw Failure.unsupported }
        let key = try validKey(key)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: String
        switch (provider, term.isEmpty) {
        case (.giphy, true):
            url = "https://api.giphy.com/v1/trending/searches?api_key=\(key)"
        case (.giphy, false):
            url = "https://api.giphy.com/v1/gifs/search/tags?api_key=\(key)&q=\(encode(String(term.prefix(50))))&limit=8"
        case (.klipy, true):
            return [] // KLIPY's native API has no trending-terms endpoint.
        default:
            url = "https://api.klipy.com/api/v1/\(key)/autocomplete/\(encode(String(term.prefix(100))))?limit=8"
        }
        return try suggestionTerms(try await send(try request(url), transport))
    }

    // MARK: Requests

    /// nil when `page` is past the provider's pagination cap (GIPHY offsets).
    static func fetchRequest(provider: CXGIFProvider, kind: CXGIFKind, query: String, page: Int,
                             key: String) throws -> URLRequest? {
        let key = try validKey(key)
        let section = try endpoint(provider, kind)
        let page = max(1, page)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let search = !term.isEmpty
        switch provider {
        case .giphy:
            let offset = (page - 1) * perPage
            guard offset <= (search ? 4999 : 499) else { return nil }
            var items = [("api_key", key), ("limit", "\(perPage)"), ("offset", "\(offset)"), ("rating", "pg-13")]
            if search {
                items.insert(("q", String(term.prefix(50))), at: 1)
                if let lang = Locale.current.language.languageCode?.identifier, lang.count == 2 {
                    items.append(("lang", lang))
                }
            }
            return try request("https://api.giphy.com/v1/\(section)/\(search ? "search" : "trending")?" + encodeQuery(items))
        case .klipy:
            var items = [("page", "\(page)"), ("per_page", "\(perPage)"), ("content_filter", "medium")]
            if search { items.insert(("q", String(term.prefix(100))), at: 0) }
            if kind != .meme { items.append(("format_filter", "gif")) }
            if let region = Locale.current.region?.identifier, region.count == 2 {
                items.append(("locale", region.lowercased()))
            }
            return try request("https://api.klipy.com/api/v1/\(key)/\(section)/\(search ? "search" : "trending")?" + encodeQuery(items))
        case .commons:
            throw Failure.unsupported
        }
    }

    static func endpoint(_ provider: CXGIFProvider, _ kind: CXGIFKind) throws -> String {
        switch (provider, kind) {
        case (.giphy, .gif): "gifs"
        case (.giphy, .sticker): "stickers"
        case (.klipy, .gif): "gifs"
        case (.klipy, .sticker): "stickers"
        case (.klipy, .meme): "static-memes"
        default: throw Failure.unsupported // GIPHY has no meme type; Commons is separate.
        }
    }

    static func request(_ string: String) throws -> URLRequest {
        guard let url = URL(string: string) else { throw Failure.badResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func send(_ request: URLRequest, _ transport: Transport) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError {
            throw URLError(error.code) // Drop userInfo: its failing URL holds the key.
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw Failure.unauthorized
        case 429: throw Failure.rateLimited
        default: throw Failure.badResponse
        }
        guard data.count <= maxResponseBytes else { throw Failure.badResponse }
        return data
    }

    static let live: Transport = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    /// Anonymous per-install ID for KLIPY share events only (KLIPY asks for a stable
    /// `customer_id`). Never sent with searches.
    static let customerID: String = {
        let defaults = KeyboardBridge.sharedDefaults ?? .standard
        let name = "cx.gif.customerID"
        if let saved = defaults.string(forKey: name), UUID(uuidString: saved) != nil { return saved }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: name)
        return fresh
    }()

    // MARK: Validation and encoding

    static func validKey(_ key: String) throws -> String {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(key.count), key.allSatisfy(isToken) else { throw Failure.invalidKey }
        return key
    }

    static func isValidID(_ id: String, _ provider: CXGIFProvider) -> Bool {
        switch provider {
        case .giphy: (1...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        case .klipy: (1...160).contains(id.count) && id.allSatisfy(isToken)
        case .commons: false
        }
    }

    private static func isToken(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber || c == "-" || c == "_")
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// RFC 3986 unreserved only, so `+`, `&`, `/`, `#` and non-ASCII are always escaped once.
    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func encodeQuery(_ items: [(String, String)]) -> String {
        items.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
    }

    static func mediaURL(_ string: String?, provider: CXGIFProvider, extensions: Set<String>) -> URL? {
        guard let string, let url = URL(string: string), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),
              extensions.contains(url.pathExtension.lowercased())
        else { return nil }
        let allowed = switch provider {
        case .giphy: host.wholeMatch(of: /(media[0-9]?|i)\.giphy\.com/) != nil
        case .klipy: host.wholeMatch(of: /static[0-9]{0,2}\.klipy\.com/) != nil
        case .commons: false
        }
        return allowed ? url : nil
    }

    private static func cleanTitle(_ raw: String?, fallback: String) -> String {
        let words = (raw ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let title = String(words.joined(separator: " ").prefix(120))
        return title.isEmpty ? fallback : title
    }

    // MARK: Decoding

    struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
    }

    /// GIPHY sends sizes as strings, KLIPY as numbers.
    struct FlexInt: Decodable {
        let value: Int
        init(from decoder: any Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let int = try? box.decode(Int.self) { value = int }
            else if let text = try? box.decode(String.self), let int = Int(text) { value = int }
            else if let double = try? box.decode(Double.self), double.isFinite,
                    abs(double) < 1e12 { value = Int(double) }
            else { throw DecodingError.dataCorruptedError(in: box, debugDescription: "not a number") }
        }
    }

    struct Rendition: Decodable {
        let url: String?
        let width, height, size: FlexInt?
    }

    private struct GiphyMeta: Decodable { let status: Int? }
    private struct GiphyList: Decodable { let data: [Lossy<GiphyGIF>]; let meta: GiphyMeta? }
    private struct GiphyGIF: Decodable {
        struct User: Decodable { let display_name: String?; let username: String? }
        let id: String
        let title: String?
        let url: String?
        let username: String?
        let user: User?
        let images: [String: Lossy<Rendition>]?
    }

    /// (rendition, size must be known). Preview stays small for the strip; original is the
    /// best GIF under the pane's byte cap. `downsized` is documented as at most 2 MB.
    private static let giphyPreview = [("fixed_width_downsampled", false), ("fixed_width", false),
                                       ("fixed_width_small", false), ("preview_gif", false)]
    private static let giphyOriginal = [("original", true), ("downsized_medium", true),
                                        ("downsized", false), ("fixed_width", false)]

    static func giphyItems(_ data: Data, kind: CXGIFKind) throws -> [CXGIFItem] {
        let list = try JSONDecoder().decode(GiphyList.self, from: data)
        if let status = list.meta?.status, status != 200 { throw Failure.badResponse }
        return list.data.compactMap { $0.value.flatMap { giphyItem($0, kind: kind) } }
    }

    private static func giphyItem(_ gif: GiphyGIF, kind: CXGIFKind) -> CXGIFItem? {
        guard isValidID(gif.id, .giphy), let images = gif.images,
              let preview = pick(giphyPreview, from: images, provider: .giphy, ext: ["gif"], side: 1600),
              let original = pick(giphyOriginal, from: images, provider: .giphy, ext: ["gif"], side: maxSourceSide)
        else { return nil }
        var source = URL(string: "https://giphy.com/gifs/\(gif.id)")!
        if let page = gif.url.flatMap(URL.init(string:)), page.scheme == "https",
           ["giphy.com", "www.giphy.com"].contains(page.host?.lowercased() ?? "") { source = page }
        let name = [gif.user?.display_name, gif.user?.username, gif.username]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let credit = name.map { "\(String($0.prefix(60))) on GIPHY" } ?? "GIPHY"
        return CXGIFItem(id: gif.id, provider: .giphy, kind: kind,
                         title: cleanTitle(gif.title, fallback: kind == .sticker ? "Sticker" : "GIF"),
                         preview: preview, original: original, source: source, credit: credit)
    }

    private static func pick(_ order: [(String, Bool)], from images: [String: Lossy<Rendition>],
                             provider: CXGIFProvider, ext: Set<String>, side: Int) -> URL? {
        for (name, needsSize) in order {
            guard let rendition = images[name]?.value else { continue }
            if let url = checked(rendition, provider: provider, ext: ext, side: side, needsSize: needsSize) {
                return url
            }
        }
        return nil
    }

    private static func checked(_ r: Rendition, provider: CXGIFProvider, ext: Set<String>,
                                side: Int, needsSize: Bool) -> URL? {
        guard let url = mediaURL(r.url, provider: provider, extensions: ext) else { return nil }
        if let size = r.size?.value { guard (1...CXGIFDecoder.maxBytes).contains(size) else { return nil } }
        else if needsSize { return nil }
        for length in [r.width?.value, r.height?.value].compactMap({ $0 }) {
            guard (1...side).contains(length) else { return nil }
        }
        return url
    }

    private struct KlipyList: Decodable {
        struct Page: Decodable { let data: [Lossy<KlipyItem>] }
        let result: Bool?
        let data: Page?
    }
    private struct KlipyItem: Decodable {
        let slug: String
        let title: String?
        let type: String?
        let file: [String: [String: Lossy<Rendition>]]?
    }

    static func klipyItems(_ data: Data, kind: CXGIFKind) throws -> [CXGIFItem] {
        let list = try JSONDecoder().decode(KlipyList.self, from: data)
        guard list.result != false, let page = list.data else { throw Failure.badResponse }
        return page.data.compactMap { $0.value.flatMap { klipyItem($0, kind: kind) } }
    }

    // Search adds a tracking suffix that KLIPY omits on saved-item lookups.
    static func canonicalSlug(_ slug: String) -> String {
        let base = slug.replacing(/--k[A-Za-z0-9_-]{8}$/, with: "")
        return base.isEmpty ? slug : base
    }

    private static func klipyItem(_ item: KlipyItem, kind: CXGIFKind) -> CXGIFItem? {
        // Ads (`type == "ad"`) are HTML for a web view, which a keyboard cannot host.
        guard item.type?.lowercased() != "ad", isValidID(item.slug, .klipy), let file = item.file
        else { return nil }
        let formats = kind == .meme ? ["png", "webp"] : ["gif"]
        func pickFile(_ sizes: [String], side: Int) -> URL? {
            for format in formats {
                for size in sizes {
                    guard let rendition = file[size]?[format]?.value else { continue }
                    if let url = checked(rendition, provider: .klipy, ext: [format], side: side, needsSize: true) {
                        return url
                    }
                }
            }
            return nil
        }
        guard let preview = pickFile(["sm", "xs", "md"], side: 1600),
              let original = pickFile(["hd", "md", "sm"], side: maxSourceSide) else { return nil }
        let path = switch kind { case .gif: "gifs"; case .sticker: "stickers"; case .meme: "memes" }
        let fallback = switch kind { case .gif: "GIF"; case .sticker: "Sticker"; case .meme: "Meme" }
        return CXGIFItem(id: canonicalSlug(item.slug), provider: .klipy, kind: kind,
                         title: cleanTitle(item.title, fallback: fallback),
                         preview: preview, original: original,
                         source: URL(string: "https://klipy.com/\(path)/\(item.slug)")!, credit: "KLIPY")
    }

    private struct Names: Decodable {
        struct Name: Decodable { let name: String }
        let data: [Lossy<Name>]
    }
    private struct Terms: Decodable { let data: [Lossy<String>] }

    /// GIPHY trending terms and KLIPY autocomplete are `[String]`; GIPHY autocomplete is
    /// `[{name}]`. Deduplicated, trimmed and capped.
    static func suggestionTerms(_ data: Data) throws -> [String] {
        let decoder = JSONDecoder()
        let raw: [String]
        if let terms = try? decoder.decode(Terms.self, from: data), terms.data.contains(where: { $0.value != nil }) {
            raw = terms.data.compactMap(\.value)
        } else if let names = try? decoder.decode(Names.self, from: data) {
            raw = names.data.compactMap { $0.value?.name }
        } else if (try? decoder.decode(Terms.self, from: data)) != nil {
            raw = []
        } else {
            throw Failure.badResponse
        }
        var seen = Set<String>()
        return raw.compactMap { term -> String? in
            let clean = term.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard (1...50).contains(clean.count), seen.insert(clean.lowercased()).inserted else { return nil }
            return clean
        }.prefix(10).map { $0 }
    }
}
