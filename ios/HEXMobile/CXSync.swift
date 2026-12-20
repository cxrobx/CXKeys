import Foundation
import UIKit

/// Optional iCloud sync for snippets, links, custom commands, vocabulary and (second opt-in)
/// saved clips. Off by default. Call `CXSync.start()` once at launch; show `CXSyncSettings()`.
///
/// Needs the `com.apple.developer.ubiquity-kvstore-identifier` entitlement set to
/// `$(TeamIdentifierPrefix)com.cx.cxkeys` on this app and on the Mac companion. Without it the
/// key-value store is inert and nothing syncs (no crash).
@MainActor
enum CXSync {
    static let engine = CXSyncEngine(store: CXMobileSyncStore())

    static func start() {
        engine.start(activeNotification: UIApplication.didBecomeActiveNotification)
    }
}

/// Reads and writes the keyboard's App Group keys. Vocabulary is `CustomVocabularySettings.terms`.
@MainActor
final class CXMobileSyncStore: CXSyncLocalStore {
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    private static func key(_ kind: CXSyncKind) -> String? {
        switch kind {
        case .snippets: "cx.snippets"
        case .links: "cx.links"
        case .commands: "cx.commands"
        case .clips: "cx.clips"
        case .vocabulary: nil
        }
    }

    func read(_ kind: CXSyncKind) -> [CXSyncItem]? {
        guard let defaults else { return nil }
        if kind == .vocabulary {
            return CustomVocabularySettings(defaults: defaults).terms.map { CXSyncItem.from(.string($0)) }
        }
        guard let key = Self.key(kind) else { return nil }
        return CXSyncCoding.decodeArray(defaults.data(forKey: key))
    }

    func write(_ kind: CXSyncKind, items: [CXSyncItem]) {
        guard let defaults else { return }
        if kind == .vocabulary {
            CustomVocabularySettings(defaults: defaults).terms = items.compactMap(\.value.stringValue)
            return
        }
        guard let key = Self.key(kind), let data = CXSyncCoding.encodeArray(items) else { return }
        defaults.set(data, forKey: key)
        #if CX_PERSONAL
        if kind == .clips { CXPersonalBridge.write(data, to: "clips") }
        #endif
    }
}
