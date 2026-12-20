import Foundation

/// The App Group state behind `CXCorrectionStrength` and `CXHiddenSuggestions`, kept in
/// memory so the keys never read the disk on a keystroke.
///
/// - Reads come from the cache, behind one lock, from any thread: the main actor, the
///   suggestion worker's queue or the phrase worker.
/// - A write updates the cache, the App Group defaults and posts a Darwin notification, so the
///   app and every keyboard process see it. A process that gets the notification only marks
///   its cache stale; the next read reloads once.
/// - A suspended keyboard can miss the notification, so the keyboard calls `reload()` as it
///   comes up (`CXHiddenSuggestions.reload()` / `CXCorrectionStrength.reload()` are the same).
/// - Under XCTest the store starts in memory with no defaults, so a strength or hidden word
///   set in the simulator's app never changes another test; tests that want persistence pass
///   their own suite to `useDefaults(_:)`.
nonisolated enum CXCorrectionStore {
    static let strengthKey = "keyboard.correctionStrength"
    static let hiddenKey = "keyboard.hiddenSuggestions"
    static let changedNotification = "com.cx.cxkeys.keyboard.correctionChanged"
    /// Hidden entries kept at most; past it the oldest go first.
    static let maxHidden = 2_000
    /// The longest entry kept, in characters: a word or a short phrase.
    static let maxLength = 64

    private struct State {
        var defaults: UserDefaults?
        var loaded = false
        var strength: CXCorrectionStrength = .balanced
        /// Normalised entries, oldest first.
        var hidden: [String] = []
        var hiddenSet: Set<String> = []
        /// Bumped whenever the strength or the hidden list changes.
        var generation: UInt64 = 0
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = State(defaults: initialDefaults)

    private static var initialDefaults: UserDefaults? {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? KeyboardBridge.sharedDefaults : nil
    }

    // MARK: - Reads

    static var generation: UInt64 {
        withLoaded { $0.generation }
    }

    static var strength: CXCorrectionStrength {
        withLoaded { $0.strength }
    }

    static var hiddenSet: Set<String> {
        withLoaded { $0.hiddenSet }
    }

    static var hiddenEntries: [String] {
        withLoaded { $0.hidden }
    }

    // MARK: - Writes

    static func setStrength(_ strength: CXCorrectionStrength) {
        let changed: Bool = withLoaded { state in
            let resetStoredValue = strength == .balanced && state.defaults?.object(forKey: strengthKey) != nil
            guard state.strength != strength || resetStoredValue else { return false }
            state.strength = strength
            state.generation &+= 1
            if strength == .balanced {
                state.defaults?.removeObject(forKey: strengthKey)
            } else {
                state.defaults?.set(strength.rawValue, forKey: strengthKey)
            }
            return true
        }
        if changed { postChange() }
    }

    /// Applies `change` to the hidden entries (oldest first) and stores the result when it differs.
    static func updateHidden(_ change: (inout [String]) -> Void) {
        let changed: Bool = withLoaded { state in
            var next = state.hidden
            change(&next)
            if next.count > maxHidden { next.removeFirst(next.count - maxHidden) }
            guard next != state.hidden else { return false }
            state.hidden = next
            state.hiddenSet = Set(next)
            state.generation &+= 1
            if next.isEmpty {
                state.defaults?.removeObject(forKey: hiddenKey)
            } else {
                state.defaults?.set(next, forKey: hiddenKey)
            }
            return true
        }
        if changed { postChange() }
    }

    // MARK: - Lifecycle

    /// Reads the App Group again now. The keyboard calls it as it appears (a change made in
    /// the app while it was suspended may not have reached it); cheap, and idempotent.
    static func reload() {
        observeChanges()
        lock.lock()
        state.loaded = false
        load(&state)
        lock.unlock()
    }

    /// Tests: back the store with `defaults` (an isolated suite, or nil for memory only) and
    /// start from what it holds. Returns the defaults it used before, to restore in tearDown.
    @discardableResult
    static func useDefaults(_ defaults: UserDefaults?) -> UserDefaults? {
        lock.lock()
        defer { lock.unlock() }
        let previous = state.defaults
        let generation = state.generation &+ 1
        state = State(defaults: defaults)
        state.generation = generation
        load(&state)
        return previous
    }

    // MARK: - Internals

    private static func withLoaded<T>(_ body: (inout State) -> T) -> T {
        observeChanges()
        lock.lock()
        defer { lock.unlock() }
        if !state.loaded { load(&state) }
        return body(&state)
    }

    /// Reads `state.defaults` into the cache, bumping the generation only when something changed.
    private static func load(_ state: inout State) {
        defer { state.loaded = true }
        guard let defaults = state.defaults else { return }
        let strength = defaults.string(forKey: strengthKey).flatMap(CXCorrectionStrength.init(rawValue:)) ?? .balanced
        let stored = defaults.stringArray(forKey: hiddenKey) ?? []
        var seen: Set<String> = []
        let hidden = stored.compactMap(CXHiddenSuggestions.normalized).filter { seen.insert($0).inserted }.suffix(maxHidden)
        if strength != state.strength || Array(hidden) != state.hidden {
            state.strength = strength
            state.hidden = Array(hidden)
            state.hiddenSet = Set(hidden)
            state.generation &+= 1
        }
    }

    private static func markStale() {
        lock.lock()
        state.loaded = false
        lock.unlock()
    }

    private static func postChange() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(changedNotification as CFString),
            nil, nil, true
        )
    }

    private static func observeChanges() { _ = observer }

    private static let observer: Void = {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in CXCorrectionStore.markStale() },
            changedNotification as CFString,
            nil,
            .deliverImmediately
        )
    }()
}
