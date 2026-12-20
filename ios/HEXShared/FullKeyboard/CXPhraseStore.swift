import Foundation

/// Phrase predictions' switch and what they learned, in the shared App Group (Settings ›
/// Keyboard). Off by default. The keyboard learns only while this and Learn how I type are
/// both on (`FullKeyboardEngine+Phrases`); Delete what Hex learned (`TypingJournal.delete`)
/// erases it too, through `TypingJournalSettings.erasedAt`.
@MainActor
struct CXPhrasePreferences {
    enum Key {
        static let enabled = "keyboard.phrasePredictions"
        static let model = "keyboard.phrasePredictions.model.v1"
        static let generation = "keyboard.phrasePredictions.generation"
    }

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults?.bool(forKey: Key.enabled) ?? false }
        nonmutating set { defaults?.set(newValue, forKey: Key.enabled) }
    }

    /// Erases every learned phrase; an open keyboard drops what it holds (`generation`).
    func clear() {
        guard let defaults else { return }
        defaults.removeObject(forKey: Key.model)
        defaults.set(defaults.integer(forKey: Key.generation) &+ 1, forKey: Key.generation)
    }

    var hasHistory: Bool { defaults?.object(forKey: Key.model) != nil }

    /// Recurring phrase patterns saved (those the strip can offer). A keyboard still open
    /// may hold a few more until it saves (`CXPhraseStore.flush`).
    var count: Int {
        CXPhraseStore.storedModel(defaults: defaults)?.patternCount ?? 0
    }
}

/// The keyboard's copy of `CXPhraseModel`: loaded from the App Group on first use, saved a
/// moment after it learns (`saveDelay`), and dropped when Settings clears it or Delete what
/// Hex learned runs in another process.
@MainActor
final class CXPhraseStore {
    let defaults: UserDefaults?
    /// How long after learning the model is written; `flush()` writes at once.
    var saveDelay: TimeInterval = 2
    var now: () -> TimeInterval = { Date().timeIntervalSince1970 }

    private var model: CXPhraseModel?
    private var loadedGeneration = 0
    private var loadedErasedAt: TimeInterval = 0
    private var dirty = false
    private var saveScheduled = false

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    var preferences: CXPhrasePreferences { CXPhrasePreferences(defaults: defaults) }

    var isEnabled: Bool { preferences.isEnabled }

    /// Recurring patterns this keyboard holds, saved or not.
    var patternCount: Int { current().patternCount }

    /// Learns the windows `CXPhraseTracker` confirmed, in `language`.
    func learn(_ windows: [[String]], language: String) {
        guard !windows.isEmpty else { return }
        var updated = current()
        for window in windows { updated.confirm(window, language: language) }
        model = updated
        dirty = true
        scheduleSave()
    }

    func predict(context: [String], prefix: String?, language: String, maxWords: Int = 3) -> [String]? {
        current().predict(context: context, prefix: prefix, language: language, maxWords: maxWords)
    }

    /// Writes what was learned now, unless Settings cleared it meanwhile.
    func flush() {
        saveScheduled = false
        syncExternalChanges()
        guard dirty, var model, let defaults else { return }
        model.savedAt = max(now(), TypingJournalSettings(defaults: defaults).erasedAt.nextUp)
        guard let data = try? JSONEncoder().encode(model) else { return }
        defaults.set(data, forKey: CXPhrasePreferences.Key.model)
        self.model = model
        dirty = false
    }

    /// Erases every learned phrase here and in the App Group.
    func clear() {
        preferences.clear()
        model = CXPhraseModel()
        loadedGeneration = defaults?.integer(forKey: CXPhrasePreferences.Key.generation) ?? 0
        dirty = false
    }

    static func storedModel(defaults: UserDefaults?) -> CXPhraseModel? {
        guard let data = defaults?.data(forKey: CXPhrasePreferences.Key.model),
              let model = try? JSONDecoder().decode(CXPhraseModel.self, from: data),
              model.version == CXPhraseModel.currentVersion,
              model.savedAt >= TypingJournalSettings(defaults: defaults).erasedAt else { return nil }
        return model
    }

    private func current() -> CXPhraseModel {
        syncExternalChanges()
        if let model { return model }
        let loaded = Self.storedModel(defaults: defaults) ?? CXPhraseModel()
        model = loaded
        return loaded
    }

    /// Settings cleared the phrases (`generation`) or Delete what Hex learned ran (`erasedAt`)
    /// since this copy was loaded: it starts over, writing nothing back.
    private func syncExternalChanges() {
        let generation = defaults?.integer(forKey: CXPhrasePreferences.Key.generation) ?? 0
        let erasedAt = TypingJournalSettings(defaults: defaults).erasedAt
        if model == nil {
            loadedGeneration = generation
            loadedErasedAt = erasedAt
            return
        }
        if generation != loadedGeneration {
            loadedGeneration = generation
            model = nil
            dirty = false
        }
        if erasedAt > loadedErasedAt {
            loadedErasedAt = erasedAt
            model = nil
            dirty = false
        }
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay) { [weak self] in
            guard let self, self.saveScheduled else { return }
            self.flush()
        }
    }
}
