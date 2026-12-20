import Foundation
import Observation

// Shared by the iOS app (HEXMobile) and the Mac companion (ios/CXKeysMac compiles this file too).
// Pure Foundation: no HEXShared types, so both platforms build it unchanged.
//
// Model: each synced collection is a set of records keyed by item id, each with an `updatedAt`
// and a tombstone flag, stored in iCloud's key-value store (one key per collection). A local
// "shadow" (the last state this device agreed with iCloud) tells local edits and deletions apart
// from remote ones. Newer timestamp wins per item; ties keep the live local copy. With no shadow
// (first sync, or sync turned off and on again) reconciliation is a union: nothing is deleted.

// MARK: - JSON values (keeps fields this file does not know about)

nonisolated enum CXJSON: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([CXJSON])
    case object([String: CXJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([CXJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: CXJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    var stringValue: String? { if case .string(let s) = self { s } else { nil } }

    subscript(key: String) -> CXJSON? {
        get { if case .object(let o) = self { o[key] } else { nil } }
        set {
            guard case .object(var o) = self else { return }
            o[key] = newValue
            self = .object(o)
        }
    }

    /// Sorted-key JSON text: the same item always gives the same string.
    var canonical: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    static func parse(_ text: String) -> CXJSON? {
        try? JSONDecoder().decode(CXJSON.self, from: Data(text.utf8))
    }
}

// MARK: - Collections

nonisolated enum CXSyncKind: String, CaseIterable, Codable, Sendable {
    case snippets, links, commands, vocabulary, clips

    var cloudKey: String { "cx.sync.v1.\(rawValue)" }

    var title: String {
        switch self {
        case .snippets: "Snippets"
        case .links: "Links"
        case .commands: "Custom commands"
        case .vocabulary: "Vocabulary"
        case .clips: "Saved clips"
        }
    }

    /// Per-collection caps that keep the whole store well under iCloud KVS's 1 MB.
    var maxItems: Int {
        switch self {
        case .snippets: 500
        case .links: 500
        case .commands: 200
        case .vocabulary: 100
        case .clips: 50
        }
    }
}

/// One item as stored on a device: its id and its JSON (an object, or a string for vocabulary).
nonisolated struct CXSyncItem: Equatable, Sendable {
    var id: String
    var value: CXJSON

    /// Object items carry an `id` field; vocabulary terms are keyed by their lowercased spelling.
    static func from(_ value: CXJSON) -> CXSyncItem {
        if let term = value.stringValue {
            return CXSyncItem(id: term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), value: value)
        }
        if let id = value["id"]?.stringValue, !id.isEmpty {
            return CXSyncItem(id: id.uppercased(), value: value)
        }
        // No id: content-addressed, so the same item on two devices is one record.
        return CXSyncItem(id: "content:" + value.canonical, value: value)
    }
}

nonisolated struct CXSyncRecord: Codable, Equatable, Sendable {
    var id: String
    var updatedAt: Double
    var deleted: Bool
    /// Canonical JSON text of the item; nil for a tombstone.
    var payload: String?
}

nonisolated struct CXSyncEnvelope: Codable, Sendable {
    var version: Int = 1
    var records: [CXSyncRecord]
}

// MARK: - Reconciliation (pure, unit-testable)

nonisolated enum CXSyncMerge {
    static let tombstoneLifetime: Double = 90 * 24 * 3600

    struct Result: Equatable {
        /// Every record, tombstones included: becomes both the new cloud value and the new shadow.
        var records: [String: CXSyncRecord]
        /// The live items, local order first, then items new from iCloud (oldest first).
        var items: [CXSyncItem]
    }

    static func reconcile(
        local: [CXSyncItem],
        shadow: [String: CXSyncRecord]?,
        remote: [String: CXSyncRecord],
        now: Double
    ) -> Result {
        // 1. Local state as records: unchanged items keep the timestamp they were synced with.
        var mine: [String: CXSyncRecord] = [:]
        var localOrder: [String] = []
        for item in local where mine[item.id] == nil {
            let payload = item.value.canonical
            if let s = shadow?[item.id], !s.deleted, s.payload == payload {
                mine[item.id] = s
            } else {
                mine[item.id] = CXSyncRecord(id: item.id, updatedAt: now, deleted: false, payload: payload)
            }
            localOrder.append(item.id)
        }
        // Items this device had synced and no longer has were deleted here. Without a shadow we
        // cannot tell a deletion from never having had it, so nothing becomes a tombstone.
        for (id, s) in shadow ?? [:] where mine[id] == nil {
            mine[id] = s.deleted ? s : CXSyncRecord(id: id, updatedAt: now, deleted: true, payload: nil)
        }

        // 2. Per item, the newer record wins. Ties keep a live copy over a tombstone, then local.
        var merged = mine
        for (id, r) in remote {
            guard let m = merged[id] else { merged[id] = r; continue }
            if r.updatedAt > m.updatedAt || (r.updatedAt == m.updatedAt && m.deleted && !r.deleted) {
                merged[id] = r
            }
        }

        // 3. Drop old tombstones.
        merged = merged.filter { !$0.value.deleted || now - $0.value.updatedAt < tombstoneLifetime }

        // 4. Live items in a stable order.
        var items: [CXSyncItem] = []
        var placed = Set<String>()
        for id in localOrder {
            if let r = merged[id], !r.deleted, let p = r.payload, let v = CXJSON.parse(p) {
                items.append(CXSyncItem(id: id, value: v)); placed.insert(id)
            }
        }
        let incoming = merged.values
            .filter { !$0.deleted && !placed.contains($0.id) }
            .sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }
        for r in incoming {
            if let p = r.payload, let v = CXJSON.parse(p) { items.append(CXSyncItem(id: r.id, value: v)) }
        }
        return Result(records: merged, items: items)
    }
}

// MARK: - Local storage seam

/// Where a device keeps each collection. `read` returns nil when the stored data exists but cannot
/// be decoded: that collection is then skipped entirely, never overwritten.
@MainActor
protocol CXSyncLocalStore: AnyObject {
    func read(_ kind: CXSyncKind) -> [CXSyncItem]?
    func write(_ kind: CXSyncKind, items: [CXSyncItem])
}

/// The cloud seam: NSUbiquitousKeyValueStore in the apps, a dictionary in tests.
@MainActor
protocol CXSyncCloud: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CXSyncCloud {
    func set(_ data: Data, forKey key: String) { set(data as Any?, forKey: key) }
}

// MARK: - Engine

@MainActor
@Observable
final class CXSyncEngine {
    /// Posted after iCloud changes were written into local storage, so editors reload.
    static let didApplyRemote = Notification.Name("CXSyncEngine.didApplyRemote")

    private enum Key {
        static let enabled = "cx.sync.enabled"
        static let clipsEnabled = "cx.sync.clips"
        static func shadow(_ kind: CXSyncKind) -> String { "cx.sync.shadow.\(kind.rawValue)" }
    }

    /// Off by default. Turning it off forgets the shadows, so turning it on again only adds.
    var isEnabled: Bool {
        didSet {
            settings.set(isEnabled, forKey: Key.enabled)
            if isEnabled { syncNow() } else { forgetShadows() }
        }
    }

    /// Saved clips sync only with this second opt-in. Clips are only what the person saved;
    /// nothing here ever reads the pasteboard.
    var clipsEnabled: Bool {
        didSet {
            settings.set(clipsEnabled, forKey: Key.clipsEnabled)
            if clipsEnabled { syncNow() } else { settings.removeObject(forKey: Key.shadow(.clips)) }
        }
    }

    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isSyncing = false
    var iCloudAvailable: Bool { FileManager.default.ubiquityIdentityToken != nil }

    @ObservationIgnored private let store: CXSyncLocalStore
    @ObservationIgnored private let cloud: CXSyncCloud
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(
        store: CXSyncLocalStore,
        cloud: CXSyncCloud = NSUbiquitousKeyValueStore.default,
        settings: UserDefaults = .standard,
        clock: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.cloud = cloud
        self.settings = settings
        self.clock = clock
        self.isEnabled = settings.bool(forKey: Key.enabled)
        self.clipsEnabled = settings.bool(forKey: Key.clipsEnabled)
    }

    var activeKinds: [CXSyncKind] {
        CXSyncKind.allCases.filter { $0 != .clips || clipsEnabled }
    }

    /// Observe iCloud and local changes. Safe to call more than once.
    func start(activeNotification: Notification.Name? = nil) {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncNow() }
        })
        // Local edits (the app's own, and the keyboard's once the app is active again).
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSync() }
        })
        if let activeNotification {
            observers.append(center.addObserver(forName: activeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncNow() }
            })
        }
        syncNow()
    }

    /// Coalesces bursts of local edits into one sync two seconds later.
    func scheduleSync() {
        guard isEnabled, !isSyncing else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.syncNow()
        }
    }

    func syncNow() {
        guard isEnabled, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        cloud.synchronize()
        let now = clock().timeIntervalSince1970
        var appliedRemote = false
        var problems: [String] = []

        for kind in activeKinds {
            guard let local = store.read(kind) else {
                problems.append("\(kind.title): local data unreadable, skipped")
                continue
            }
            let remote: [String: CXSyncRecord]
            if let data = cloud.data(forKey: kind.cloudKey) {
                guard let env = try? JSONDecoder().decode(CXSyncEnvelope.self, from: data), env.version == 1 else {
                    problems.append("\(kind.title): iCloud copy unreadable, skipped")
                    continue
                }
                remote = Dictionary(env.records.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })
            } else {
                remote = [:]
            }
            let shadow = readShadow(kind)
            let result = CXSyncMerge.reconcile(local: local, shadow: shadow, remote: remote, now: now)
            if result.items.count > kind.maxItems {
                problems.append("\(kind.title): over the limit of \(kind.maxItems), sync paused")
                continue
            }

            if result.items.map(\.value.canonical) != local.map(\.value.canonical) {
                store.write(kind, items: result.items)
                appliedRemote = true
            }
            let records = result.records.values.sorted { $0.id < $1.id }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(CXSyncEnvelope(records: records)) {
                if data.count > 900_000 {
                    problems.append("\(kind.title): too large for iCloud, not uploaded")
                } else if data != cloud.data(forKey: kind.cloudKey) {
                    cloud.set(data, forKey: kind.cloudKey)
                }
                settings.set(data, forKey: Key.shadow(kind))
            }
        }
        cloud.synchronize()
        lastSync = clock()
        lastError = problems.isEmpty ? (iCloudAvailable ? nil : "Not signed in to iCloud") : problems.joined(separator: "\n")
        if appliedRemote { NotificationCenter.default.post(name: Self.didApplyRemote, object: self) }
    }

    private func readShadow(_ kind: CXSyncKind) -> [String: CXSyncRecord]? {
        guard let data = settings.data(forKey: Key.shadow(kind)),
              let env = try? JSONDecoder().decode(CXSyncEnvelope.self, from: data) else { return nil }
        return Dictionary(env.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func forgetShadows() {
        pending?.cancel()
        for kind in CXSyncKind.allCases { settings.removeObject(forKey: Key.shadow(kind)) }
    }
}

// MARK: - JSON array helpers for UserDefaults Data keys

nonisolated enum CXSyncCoding {
    /// nil = present but undecodable (skip); [] = absent.
    static func decodeArray(_ data: Data?) -> [CXSyncItem]? {
        guard let data, !data.isEmpty else { return [] }
        guard let values = try? JSONDecoder().decode([CXJSON].self, from: data) else { return nil }
        return values.map(CXSyncItem.from)
    }

    static func encodeArray(_ items: [CXSyncItem]) -> Data? {
        try? JSONEncoder().encode(items.map(\.value))
    }
}
