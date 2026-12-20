import Foundation

// Engine checks: run `scripts/test.sh` (builds this tool with the shared CXSyncEngine.swift).

@MainActor final class MemStore: CXSyncLocalStore {
    var data: [CXSyncKind: [CXSyncItem]] = [:]
    var corrupt: Set<CXSyncKind> = []
    func read(_ kind: CXSyncKind) -> [CXSyncItem]? { corrupt.contains(kind) ? nil : (data[kind] ?? []) }
    func write(_ kind: CXSyncKind, items: [CXSyncItem]) { data[kind] = items }
}

@MainActor final class MemCloud: CXSyncCloud {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data, forKey key: String) { values[key] = data }
    func synchronize() -> Bool { true }
}

var failures = 0
@MainActor func check(_ ok: Bool, _ msg: String, line: Int = #line) {
    if ok { print("ok   \(msg)") } else { print("FAIL \(msg) (line \(line))"); failures += 1 }
}

func snippet(_ id: String, _ trigger: String, _ body: String) -> CXSyncItem {
    CXSyncItem.from(.object(["id": .string(id), "trigger": .string(trigger), "body": .string(body), "folder": .string("")]))
}
@MainActor func triggers(_ s: MemStore) -> [String] { (s.data[.snippets] ?? []).map { $0.value["trigger"]?.stringValue ?? "?" } }

@MainActor func run() {
    var t = 1_000_000.0
    let cloud = MemCloud()
    let a = MemStore(), b = MemStore()
    let sa = UserDefaults(suiteName: "cxsync.test.a")!, sb = UserDefaults(suiteName: "cxsync.test.b")!
    sa.removePersistentDomain(forName: "cxsync.test.a"); sb.removePersistentDomain(forName: "cxsync.test.b")
    let ea = CXSyncEngine(store: a, cloud: cloud, settings: sa, clock: { Date(timeIntervalSince1970: t) })
    let eb = CXSyncEngine(store: b, cloud: cloud, settings: sb, clock: { Date(timeIntervalSince1970: t) })

    a.data[.snippets] = [snippet("A1", "addr", "1 Main St"), snippet("A2", "sig", "Chris")]
    a.data[.commands] = [CXSyncItem.from(.object(["id": .string("C1"), "name": .string("Fix"), "extra": .object(["n": .int(3), "on": .bool(true)])]))]
    a.data[.clips] = [CXSyncItem.from(.object(["id": .string("K1"), "text": .string("secret clip")]))]
    b.data[.snippets] = [snippet("B1", "zip", "02138")]
    b.data[.vocabulary] = [CXSyncItem.from(.string("Fable"))]

    ea.syncNow()
    check(cloud.values.isEmpty, "sync is off by default: nothing uploaded")

    ea.isEnabled = true
    check(cloud.values["cx.sync.v1.clips"] == nil, "clips not uploaded without second opt-in")
    t += 10
    eb.isEnabled = true
    check(Set(triggers(b)) == ["zip", "addr", "sig"], "first sync on B is a union")
    check(triggers(b).first == "zip", "B keeps its local order first")
    check(b.data[.commands]?.first?.value["extra"]?["n"] == .int(3), "unknown command fields and ints survive")
    check(b.data[.clips] == nil, "B received no clips")
    t += 10; ea.syncNow()
    check(Set(triggers(a)) == ["zip", "addr", "sig"], "A converges")
    check(a.data[.vocabulary]?.first?.value == .string("Fable"), "vocabulary syncs")

    // Edit on A, delete on B.
    t += 10
    a.data[.snippets]![0] = snippet("A1", "addr", "2 Elm St")
    ea.syncNow()
    t += 10
    b.data[.snippets]!.removeAll { $0.id == "A2" }
    eb.syncNow()
    check(b.data[.snippets]!.first { $0.id == "A1" }?.value["body"] == .string("2 Elm St"), "edit propagates")
    t += 10; ea.syncNow()
    check(!triggers(a).contains("sig"), "deletion propagates")

    // Concurrent edit vs delete: newer edit wins, nothing lost.
    t += 10; b.data[.snippets]!.removeAll { $0.id == "B1" }; eb.syncNow()
    t += 10; a.data[.snippets] = a.data[.snippets]!.map { $0.id == "B1" ? snippet("B1", "zip", "02139") : $0 }; ea.syncNow()
    t += 10; eb.syncNow()
    check(b.data[.snippets]!.contains { $0.id == "B1" && $0.value["body"] == .string("02139") }, "later edit beats earlier delete")

    // Off and on again never deletes local items.
    eb.isEnabled = false
    b.data[.snippets]!.append(snippet("B9", "new", "while off"))
    t += 10; ea.syncNow()
    t += 10; eb.isEnabled = true
    t += 10; ea.syncNow()
    check(triggers(a).contains("new"), "item added while off reaches A after re-enable")

    // Corrupt local data is skipped, not overwritten.
    a.corrupt = [.links]
    cloud.values["cx.sync.v1.links"] = try! JSONEncoder().encode(CXSyncEnvelope(records: [CXSyncRecord(id: "L1", updatedAt: t, deleted: false, payload: #"{"id":"L1","title":"x","url":"y"}"#)]))
    t += 10; ea.syncNow()
    check(a.data[.links] == nil && (ea.lastError ?? "").contains("Links"), "unreadable local collection skipped")

    // Clips opt-in.
    t += 10; ea.clipsEnabled = true
    t += 10; eb.clipsEnabled = true
    check(b.data[.clips]?.first?.value["text"] == .string("secret clip"), "clips sync once both opt in")

    // Never truncate local records when two libraries exceed the shared budget.
    a.data[.snippets] = (0...500).map { snippet("big-\($0)", "t\($0)", "body") }
    t += 10; ea.syncNow()
    check(a.data[.snippets]?.count == 501 && (ea.lastError ?? "").contains("over the limit"),
          "oversized local library preserved")

    // Encoding round-trip matches the iOS struct shape.
    struct Snippet: Codable { var id: UUID; var trigger: String; var body: String; var folder: String }
    let data = CXSyncCoding.encodeArray([snippet(UUID().uuidString, "t", "b")])!
    check((try? JSONDecoder().decode([Snippet].self, from: data))?.count == 1, "written data decodes as iOS Snippet")

    print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}

MainActor.assumeIsolated { run() }
