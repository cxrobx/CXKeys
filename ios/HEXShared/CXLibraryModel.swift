import Foundation
import ImageIO
import UIKit

/// Pasteboard access for the library. Only call with Full Access.
@MainActor
enum CXLibraryPasteboard {
    static func text() -> String? {
        let board = UIPasteboard.general
        if board.hasStrings, let string = board.string { return string }
        if board.hasURLs, let url = board.url { return url.absoluteString }
        return nil
    }

    static func copy(_ string: String) { UIPasteboard.general.string = string }
}

/// Pinned clip IDs. Local to this device (never part of the `cx.clips` sync shape).
struct CXLibraryPins {
    static let key = "cx.clips.pinned.local"
    let defaults: UserDefaults?

    init(store: CXLibraryStore) { defaults = store.defaults }

    func ids() -> Set<UUID> {
        Set((defaults?.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    func isPinned(_ id: UUID) -> Bool { ids().contains(id) }

    @discardableResult
    func toggle(_ id: UUID) -> Set<UUID> {
        var set = ids()
        if set.remove(id) == nil { set.insert(id) }
        write(set)
        return set
    }

    /// Drops pins whose clip no longer exists.
    @discardableResult
    func prune(keeping clips: [CXClip]) -> Set<UUID> {
        let live = Set(clips.map(\.id))
        let set = ids().intersection(live)
        if set != ids() { write(set) }
        return set
    }

    func clear() { defaults?.removeObject(forKey: Self.key) }

    /// Pinned first, each group in stored (newest first) order.
    static func ordered(_ clips: [CXClip], pinned: Set<UUID>) -> [CXClip] {
        clips.filter { pinned.contains($0.id) } + clips.filter { !pinned.contains($0.id) }
    }

    private func write(_ set: Set<UUID>) {
        defaults?.set(set.map(\.uuidString).sorted(), forKey: Self.key)
    }
}

/// Pure helpers for inline creation and favicon fallbacks. No network.
enum CXLibraryDraft {
    /// Turns typed text into a link URL: adds https:// when there's no scheme. Nil when unusable.
    static func linkURL(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        if let url = URL(string: t), let scheme = url.scheme, !scheme.isEmpty,
           t.contains(":") { return t }
        guard t.contains("."), URL(string: "https://" + t)?.host != nil else { return nil }
        return "https://" + t
    }

    /// The bare host without "www.", or the raw string when it has none.
    static func domain(_ url: String) -> String {
        let host = URL(string: url)?.host ?? URL(string: "https://" + url)?.host ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Title for a new link: the domain's first label, capitalized ("github.com" → "Github").
    static func linkTitle(_ url: String) -> String {
        let first = domain(url).split(separator: ".").first.map(String.init) ?? url
        return first.prefix(1).uppercased() + first.dropFirst()
    }

    /// One or two letters for the monogram favicon.
    static func monogram(_ link: CXLink) -> String {
        let source = link.title.trimmingCharacters(in: .whitespaces).isEmpty ? domain(link.url) : link.title
        let letters = source.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? "#" : String(letters.prefix(1)).uppercased()
    }

    /// Stable hue (0...1) per domain, so a site keeps its tile colour.
    static func hue(_ url: String) -> Double {
        var h: UInt32 = 2166136261
        for b in domain(url).lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 360) / 360
    }

    /// Suggested trigger for a body: ";" + up to 6 lowercase letters of its first word.
    static func trigger(for body: String, existing: [CXSnippet]) -> String {
        let word = body.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init) ?? "snip"
        let base = ";" + word.lowercased().prefix(6)
        let taken = Set(existing.map(\.trigger))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains(base + "\(n)") { n += 1 }
        return base + "\(n)"
    }

    /// Normalizes a typed trigger; nil when empty or containing whitespace.
    static func cleanTrigger(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        return t
    }
}

/// Fetch only on an explicit tap. Never send a saved path, query, credentials or referrer.
/// Only the small, re-encoded icon is shared between the app and keyboard on this device.
enum CXSiteIcon {
    static func address(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host,
              host.contains("."), url.user == nil, url.password == nil else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/favicon.ico"
        return parts.url
    }

    private static func file(_ link: CXLink) -> URL? {
        guard let host = address(link.url)?.host, !host.contains("/") else { return nil }
        #if CX_PERSONAL
        let root: URL? = URL.cachesDirectory
        #else
        let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup)?
            .appending(path: "Library/Caches")
        #endif
        return root?.appending(path: "CXSiteIcons").appending(path: "\(link.id.uuidString)-\(host).png")
    }

    static func cached(_ link: CXLink) -> UIImage? {
        guard let path = file(link) else { return nil }
        return UIImage(contentsOfFile: path.path)
    }

    static func remove(_ link: CXLink) {
        if let path = file(link) { try? FileManager.default.removeItem(at: path) }
    }

    private final class SameSite: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard request.url?.scheme == "https", request.url?.host == task.originalRequest?.url?.host,
                  request.url?.user == nil, request.url?.password == nil else { return nil }
            return request
        }
    }

    static func download(_ link: CXLink) async throws {
        guard let address = address(link.url), let path = file(link) else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config, delegate: SameSite(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: address)
        let limit = 256 * 1024
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit
        else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 64]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let png = UIImage(cgImage: thumb).pngData() else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: path, options: .atomic)
    }
}
