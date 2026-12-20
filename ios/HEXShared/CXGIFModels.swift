import Foundation
import Security

enum CXGIFProvider: String, CaseIterable, Codable, Sendable {
    case giphy, klipy, commons

    var title: String {
        switch self {
        case .giphy: "GIPHY"
        case .klipy: "KLIPY"
        case .commons: "Wikimedia Commons"
        }
    }

    var kinds: [CXGIFKind] {
        switch self {
        case .giphy: [.gif, .sticker]
        case .klipy: [.gif, .sticker, .meme]
        case .commons: [.gif]
        }
    }

    var placeholder: String {
        switch self {
        case .giphy: "Search GIPHY"
        case .klipy: "Search KLIPY"
        case .commons: "Search GIFs"
        }
    }

    var dashboard: URL? {
        switch self {
        case .giphy: URL(string: "https://developers.giphy.com/dashboard/")
        case .klipy: URL(string: "https://partner.klipy.com/")
        case .commons: nil
        }
    }
}

enum CXGIFKind: String, CaseIterable, Codable, Sendable {
    case gif, sticker, meme
    var title: String {
        switch self {
        case .gif: "GIFs"
        case .sticker: "Stickers"
        case .meme: "Memes"
        }
    }
}

enum CXGIFSection: String, CaseIterable, Codable, Sendable {
    case explore, favorites, recent
    var title: String {
        switch self {
        case .explore: "Trending"
        case .favorites: "Favorites"
        case .recent: "Recent"
        }
    }
}

struct CXGIFItem: Identifiable, Equatable, Sendable {
    let id: String
    let provider: CXGIFProvider
    let kind: CXGIFKind
    let title: String
    let preview: URL
    let original: URL
    let source: URL
    let credit: String
}

nonisolated enum CXGIFCredentials {
    private static func query(_ provider: CXGIFProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.cx.cxkeys.gif",
         kSecAttrAccount as String: provider.rawValue,
         kSecAttrAccessGroup as String: CXPersonalBridge.group]
    }

    static func read(_ provider: CXGIFProvider) -> String? {
        guard provider != .commons else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if provider == .giphy, ProcessInfo.processInfo.arguments.contains("--cx-gif-live"),
           let token = getenv("CXKEYS_PREVIEW_GIPHY") { return String(cString: token) }
        #endif
        var request = query(provider)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String?, for provider: CXGIFProvider) -> Bool {
        guard provider != .commons else { return false }
        var request = query(provider)
        guard let key else {
            let status = SecItemDelete(request as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 512, !value.contains(where: \.isWhitespace) else { return false }
        let data = Data(value.utf8)
        let status = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        request[kSecValueData as String] = data
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }
}

/// Only opaque IDs (Commons file titles for Wikimedia), scoped to a provider and format.
/// Resolve fresh URLs when opening a collection. Never persist queries or downloaded media.
struct CXGIFPreferences {
    let defaults: UserDefaults
    @MainActor init() { defaults = KeyboardBridge.sharedDefaults ?? .standard }
    init(defaults: UserDefaults) { self.defaults = defaults }

    var preferred: CXGIFProvider {
        get { defaults.string(forKey: "cx.gif.provider").flatMap(CXGIFProvider.init) ?? .giphy }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "cx.gif.provider") }
    }

    var onlineSuggestions: Bool {
        get { defaults.bool(forKey: "cx.gif.suggestions") }
        nonmutating set { defaults.set(newValue, forKey: "cx.gif.suggestions") }
    }

    var rememberRecent: Bool {
        get { defaults.object(forKey: "cx.gif.recent") as? Bool ?? true }
        nonmutating set {
            defaults.set(newValue, forKey: "cx.gif.recent")
            if !newValue { clear(.recent) }
        }
    }

    func effective(available: (CXGIFProvider) -> Bool) -> CXGIFProvider {
        if preferred == .commons || available(preferred) { return preferred }
        return [.giphy, .klipy].first(where: available) ?? .commons
    }

    private func storage(_ provider: CXGIFProvider, _ kind: CXGIFKind, _ section: CXGIFSection) -> String {
        "cx.gif.ids.\(provider.rawValue).\(kind.rawValue).\(section.rawValue)"
    }

    func ids(_ provider: CXGIFProvider, _ kind: CXGIFKind, _ section: CXGIFSection) -> [String] {
        let saved = defaults.stringArray(forKey: storage(provider, kind, section)) ?? []
        guard provider == .klipy else { return saved }
        var seen = Set<String>()
        return saved.map(CXGIFService.canonicalSlug).filter { seen.insert($0).inserted }
    }

    @discardableResult
    func mark(_ item: CXGIFItem, in section: CXGIFSection) -> [String] {
        var list = ids(item.provider, item.kind, section)
        guard section != .explore, section != .recent || rememberRecent else { return list }
        let wasPresent = list.contains(item.id)
        list.removeAll { $0 == item.id }
        if section == .recent || !wasPresent { list.insert(item.id, at: 0) }
        list = Array(list.prefix(section == .recent ? 20 : 50))
        defaults.set(list, forKey: storage(item.provider, item.kind, section))
        return list
    }

    func clear(_ section: CXGIFSection) {
        for provider in CXGIFProvider.allCases {
            for kind in provider.kinds {
                defaults.removeObject(forKey: storage(provider, kind, section))
            }
        }
    }
}
