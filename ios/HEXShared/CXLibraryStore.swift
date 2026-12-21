import Foundation

// CXKeys library: snippets, quicklinks and an explicit clipboard history, kept as JSON
// `Data` in the App Group defaults so the app, the keyboard and the Mac sync share them.
// The encoded shape is exactly the sync contract — no extra fields:
//   cx.snippets  [{id, trigger, body, folder}]
//   cx.links     [{id, title, url}]
//   cx.clips     [{id, text}]

struct CXSnippet: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var trigger: String
    var body: String
    var folder: String

    init(id: UUID = UUID(), trigger: String, body: String, folder: String = "") {
        self.id = id
        self.trigger = trigger
        self.body = body
        self.folder = folder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        trigger = try c.decode(String.self, forKey: .trigger)
        body = try c.decode(String.self, forKey: .body)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
    }
}

struct CXLink: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var url: String

    init(id: UUID = UUID(), title: String, url: String) {
        self.id = id
        self.title = title
        self.url = url
    }

    /// The URL to open, when the string is one iOS can open (scheme required).
    var openableURL: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed), let scheme = parsed.scheme, !scheme.isEmpty else {
            return nil
        }
        return parsed
    }
}

struct CXClip: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var text: String

    init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
    }
}

/// Decodes an array, skipping elements that don't parse instead of losing the whole list.
private struct CXLossy<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                out.append(element)
            } else if (try? container.decode(CXSkip.self)) == nil {
                break // A non-object element can't be skipped; keep what parsed.
            }
        }
        elements = out
    }

    private struct CXSkip: Decodable {}
}

struct CXLibraryStore: @unchecked Sendable {
    static let snippetsKey = "cx.snippets"
    static let linksKey = "cx.links"
    static let clipsKey = "cx.clips"
    /// Clipboard history keeps at most this many entries (newest first).
    static let clipLimit = 50

    let defaults: UserDefaults?

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    // MARK: Snippets

    func snippets() -> [CXSnippet] { load(Self.snippetsKey) }
    func saveSnippets(_ value: [CXSnippet]) { save(value, Self.snippetsKey) }

    // MARK: Links

    func links() -> [CXLink] { load(Self.linksKey) }
    func saveLinks(_ value: [CXLink]) { save(value, Self.linksKey) }

    // MARK: Clips

    func clips() -> [CXClip] { load(Self.clipsKey) }
    func saveClips(_ value: [CXClip]) { save(Array(value.prefix(Self.clipLimit)), Self.clipsKey) }

    /// Adds text the user explicitly chose to keep. A duplicate moves to the top.
    @discardableResult
    func addClip(_ text: String) -> [CXClip] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return clips() }
        var list = clips()
        let clip = list.first(where: { $0.text == text }) ?? CXClip(text: text)
        list.removeAll { $0.text == text }
        list.insert(clip, at: 0)
        saveClips(list)
        return clips()
    }

    @discardableResult
    func deleteClip(id: UUID) -> [CXClip] {
        saveClips(clips().filter { $0.id != id })
        return clips()
    }

    func clearClips() {
        defaults?.removeObject(forKey: Self.clipsKey)
        CXLibraryPins(store: self).clear()
        #if CX_PERSONAL
        if defaults === KeyboardBridge.sharedDefaults { CXPersonalBridge.write(Data("[]".utf8), to: "clips") }
        #endif
    }

    // MARK: Storage

    private func load<T: Decodable>(_ key: String) -> [T] {
        guard let data = defaults?.data(forKey: key),
              let decoded = try? JSONDecoder().decode(CXLossy<T>.self, from: data) else {
            return []
        }
        return decoded.elements
    }

    private func save<T: Encodable>(_ value: [T], _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults?.set(data, forKey: key)
        #if CX_PERSONAL
        if key == Self.clipsKey, defaults === KeyboardBridge.sharedDefaults {
            CXPersonalBridge.write(data, to: "clips")
        }
        #endif
    }
}

// MARK: - Folders and search

enum CXLibraryFilter {
    /// Folder names in first-seen order, skipping the unfiled ("") folder.
    static func folders(_ snippets: [CXSnippet]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for snippet in snippets {
            let name = snippet.folder.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, seen.insert(name).inserted { out.append(name) }
        }
        return out
    }

    /// `folder == nil` means every folder. Query matches trigger, body or folder, case-insensitively.
    static func snippets(_ snippets: [CXSnippet], folder: String?, query: String) -> [CXSnippet] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return snippets.filter { snippet in
            if let folder, snippet.folder.trimmingCharacters(in: .whitespaces) != folder { return false }
            guard !q.isEmpty else { return true }
            return snippet.trigger.localizedCaseInsensitiveContains(q)
                || snippet.body.localizedCaseInsensitiveContains(q)
                || snippet.folder.localizedCaseInsensitiveContains(q)
        }
    }

    static func links(_ links: [CXLink], query: String) -> [CXLink] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return links }
        return links.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q)
        }
    }

    static func clips(_ clips: [CXClip], query: String) -> [CXClip] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return clips }
        return clips.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }
}

// MARK: - Dynamic variables

/// Expands `{date}`, `{time}`, `{datetime}`, `{date:<format>}`, `{clipboard}` in a snippet body.
/// Unknown placeholders are left as typed. `{clipboard}` becomes "" when no clipboard is available.
enum CXLibraryVariables {
    static let help = "{date} {time} {datetime} {date:yyyy-MM-dd} {clipboard}"

    static func render(
        _ body: String,
        now: Date = Date(),
        locale: Locale = .current,
        timeZone: TimeZone = .current,
        clipboard: () -> String?
    ) -> String {
        guard body.contains("{") else { return body }
        var out = ""
        var rest = Substring(body)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else {
                out += rest[open...]
                return out
            }
            let token = String(rest[rest.index(after: open)..<close])
            if let value = value(for: token, now: now, locale: locale, timeZone: timeZone, clipboard: clipboard) {
                out += value
            } else {
                out += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        out += rest
        return out
    }

    private static func value(
        for token: String,
        now: Date,
        locale: Locale,
        timeZone: TimeZone,
        clipboard: () -> String?
    ) -> String? {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        switch token.lowercased() {
        case "date":
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: now)
        case "time":
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return formatter.string(from: now)
        case "datetime":
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: now)
        case "clipboard":
            return clipboard() ?? ""
        default:
            guard token.lowercased().hasPrefix("date:") else { return nil }
            let format = String(token.dropFirst("date:".count))
            guard !format.isEmpty else { return nil }
            formatter.dateFormat = format
            return formatter.string(from: now)
        }
    }
}

// MARK: - Expansion matching

/// What to change in the field after a space: delete `deleteCount` characters before the
/// cursor (trigger + space) and insert `insertion`.
struct CXExpansionEdit: Equatable, Sendable {
    let deleteCount: Int
    let insertion: String
}

enum CXExpansionMatcher {
    /// Matches when the text before the cursor ends in `<trigger> ` and the trigger is a whole
    /// token (start of text or preceded by whitespace). Exact, case-sensitive match; the longest
    /// trigger wins. Returns nil when nothing matches.
    static func edit(
        before context: String?,
        snippets: [CXSnippet],
        render: (String) -> String
    ) -> CXExpansionEdit? {
        guard let context, context.hasSuffix(" ") else { return nil }
        let head = context.dropLast()
        let candidates = snippets
            .filter { !$0.trigger.isEmpty && !$0.trigger.contains(where: \.isWhitespace) }
            .sorted { $0.trigger.count > $1.trigger.count }
        for snippet in candidates where head.hasSuffix(snippet.trigger) {
            let start = head.index(head.endIndex, offsetBy: -snippet.trigger.count)
            if start != head.startIndex, !head[head.index(before: start)].isWhitespace { continue }
            return CXExpansionEdit(
                deleteCount: snippet.trigger.count + 1,
                insertion: render(snippet.body) + " "
            )
        }
        return nil
    }
}
