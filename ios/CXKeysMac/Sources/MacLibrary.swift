import Foundation
import Observation

/// The Mac's copy of the synced collections, in its own UserDefaults under the same keys the
/// iOS keyboard uses (`cx.snippets`, `cx.links`, `cx.commands`, `cx.clips`) plus `cx.vocabulary`.
/// Items stay as JSON objects so fields the Mac does not edit (added on iOS later) survive.
@MainActor
final class MacSyncStore: CXSyncLocalStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static func key(_ kind: CXSyncKind) -> String { "cx.\(kind.rawValue)" }

    func read(_ kind: CXSyncKind) -> [CXSyncItem]? {
        if kind == .vocabulary {
            return (defaults.stringArray(forKey: Self.key(kind)) ?? []).map { CXSyncItem.from(.string($0)) }
        }
        return CXSyncCoding.decodeArray(defaults.data(forKey: Self.key(kind)))
    }

    func write(_ kind: CXSyncKind, items: [CXSyncItem]) {
        if kind == .vocabulary {
            defaults.set(items.compactMap(\.value.stringValue), forKey: Self.key(kind))
        } else if let data = CXSyncCoding.encodeArray(items) {
            defaults.set(data, forKey: Self.key(kind))
        }
    }
}

/// An editable item: its id and its JSON object fields.
struct LibraryItem: Identifiable, Hashable {
    var id: String
    var fields: [String: CXJSON]

    func string(_ key: String) -> String { fields[key]?.stringValue ?? "" }

    var json: CXJSON {
        var f = fields
        f["id"] = .string(id)
        return .object(f)
    }
}

@MainActor
@Observable
final class MacLibrary {
    var snippets: [LibraryItem] = []
    var links: [LibraryItem] = []
    var commands: [LibraryItem] = []
    var clips: [LibraryItem] = []
    var vocabulary: [String] = []

    @ObservationIgnored let store: MacSyncStore
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(store: MacSyncStore) {
        self.store = store
        reload()
        observer = NotificationCenter.default.addObserver(forName: CXSyncEngine.didApplyRemote, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        snippets = items(.snippets)
        links = items(.links)
        commands = items(.commands)
        clips = items(.clips)
        vocabulary = (store.read(.vocabulary) ?? []).compactMap(\.value.stringValue)
    }

    private func items(_ kind: CXSyncKind) -> [LibraryItem] {
        (store.read(kind) ?? []).map { item in
            var fields: [String: CXJSON] = [:]
            if case .object(let o) = item.value { fields = o }
            let id = fields["id"]?.stringValue ?? UUID().uuidString
            fields["id"] = nil
            return LibraryItem(id: id, fields: fields)
        }
    }

    func save(_ kind: CXSyncKind) {
        switch kind {
        case .vocabulary:
            store.write(.vocabulary, items: vocabulary.map { CXSyncItem.from(.string($0)) })
        default:
            store.write(kind, items: list(kind).map { CXSyncItem.from($0.json) })
        }
    }

    func list(_ kind: CXSyncKind) -> [LibraryItem] {
        switch kind {
        case .snippets: snippets
        case .links: links
        case .commands: commands
        case .clips: clips
        case .vocabulary: []
        }
    }

    func setList(_ kind: CXSyncKind, _ value: [LibraryItem]) {
        switch kind {
        case .snippets: snippets = value
        case .links: links = value
        case .commands: commands = value
        case .clips: clips = value
        case .vocabulary: break
        }
        save(kind)
    }

    /// A new item with the fields the iOS keyboard expects for that collection.
    func add(_ kind: CXSyncKind) -> LibraryItem {
        let fields: [String: CXJSON] = switch kind {
        case .snippets: ["trigger": .string(""), "body": .string(""), "folder": .string("")]
        case .links: ["title": .string(""), "url": .string("")]
        case .clips: ["text": .string("")]
        case .commands: ["name": .string(""), "prompt": .string("")]
        case .vocabulary: [:]
        }
        let item = LibraryItem(id: UUID().uuidString, fields: fields)
        setList(kind, list(kind) + [item])
        return item
    }

    func addTerm(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 64, !vocabulary.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }),
              vocabulary.count < CXSyncKind.vocabulary.maxItems else { return }
        vocabulary.append(t)
        save(.vocabulary)
    }
}
