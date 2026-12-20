import CoreGraphics
import Foundation

/// One button on the full keyboard's toolbar. The raw value is the ID handed to
/// `CXTools.present(_:from:)`; dictation and split layout are handled locally.
nonisolated enum CXToolbarAction: String, CaseIterable, Sendable, Identifiable {
    case splitKeyboard
    case ai
    case clipboard
    case snippets
    case links
    case gif
    case translate
    case dictate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .splitKeyboard: String(localized: "Split keyboard")
        case .ai: String(localized: "AI")
        case .clipboard: String(localized: "Clipboard")
        case .snippets: String(localized: "Snippets")
        case .links: String(localized: "Links")
        case .gif: String(localized: "GIF")
        case .translate: String(localized: "Translate")
        case .dictate: String(localized: "Dictate")
        }
    }

    /// SF Symbol for the toolbar button and the settings row.
    var symbol: String {
        switch self {
        case .splitKeyboard: "rectangle.split.2x1"
        case .ai: "sparkles"
        case .clipboard: "doc.on.clipboard"
        case .snippets: "text.quote"
        case .links: "link"
        case .gif: "photo.on.rectangle.angled"
        case .translate: "character.bubble"
        case .dictate: "mic"
        }
    }
}

/// How the Duo lays out its keyboard in one posture.
nonisolated enum CXKeyboardSplitMode: String, CaseIterable, Sendable, Identifiable {
    /// Apple's behaviour: split only unfolded and upright.
    case automatic
    /// One keyboard, never split.
    case joined
    /// Split wherever the screen is wide enough for two halves at Apple's key size.
    case split

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .joined: String(localized: "Joined")
        case .split: String(localized: "Split")
        }
    }
}

/// Settings › Layout: the toolbar's buttons and order, haptic intensity, and the Duo's split
/// keyboard per posture with its thumb reach. Stored in the App Group so Hex and the keyboard
/// read the same values; every key is `cxlayout.*`.
@MainActor
struct CXLayoutPreferences {
    enum Key {
        static let toolbarEnabled = "cxlayout.toolbarEnabled"
        static let toolbarPersistent = "cxlayout.toolbarPersistent"
        static let toolbarOrder = "cxlayout.toolbarOrder"
        static let toolbarHidden = "cxlayout.toolbarHidden"
        static let hapticIntensity = "cxlayout.hapticIntensity"
        static let foldedMode = "cxlayout.foldedMode"
        static let unfoldedMode = "cxlayout.unfoldedMode"
        static let thumbReach = "cxlayout.thumbReach"
    }

    /// The 678 pt landscape cover can lose 75 pt per side to the host's safe area.
    /// Leave a small tolerance for rounding, while excluding the upright cover.
    nonisolated static let minimumSplitWidth: CGFloat = 520

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    // MARK: Toolbar

    /// The toolbar shows at all (`toolbarPersistent` says where). On by default.
    var toolbarEnabled: Bool {
        get { defaults?.object(forKey: Key.toolbarEnabled) as? Bool ?? true }
        nonmutating set { defaults?.set(newValue, forKey: Key.toolbarEnabled) }
    }

    /// The tools stay beside the suggestions while you type (`CXToolbarPlacement`): a Tools
    /// button on a phone-width strip, as many as fit on the Duo's wider ones, and on its split
    /// keyboard the band over the other half. Off is the classic toolbar, shown in the strip's
    /// place only while there's nothing to suggest. On by default.
    var toolbarPersistent: Bool {
        get { defaults?.object(forKey: Key.toolbarPersistent) as? Bool ?? true }
        nonmutating set { defaults?.set(newValue, forKey: Key.toolbarPersistent) }
    }

    /// Every action in the order chosen: saved ones first (unknown IDs dropped, duplicates
    /// kept once), then any action added since, in its default place.
    var toolbarOrder: [CXToolbarAction] {
        get { Self.normalizedOrder(defaults?.stringArray(forKey: Key.toolbarOrder) ?? []) }
        nonmutating set { defaults?.set(Self.normalizedOrder(newValue.map(\.rawValue)).map(\.rawValue), forKey: Key.toolbarOrder) }
    }

    var hiddenActions: Set<CXToolbarAction> {
        get { Set((defaults?.stringArray(forKey: Key.toolbarHidden) ?? []).compactMap(CXToolbarAction.init(rawValue:))) }
        nonmutating set { defaults?.set(newValue.map(\.rawValue).sorted(), forKey: Key.toolbarHidden) }
    }

    /// The buttons the toolbar draws, in order.
    var visibleActions: [CXToolbarAction] {
        let hidden = hiddenActions
        return toolbarOrder.filter { !hidden.contains($0) }
    }

    static func normalizedOrder(_ raw: [String]) -> [CXToolbarAction] {
        var seen = Set<CXToolbarAction>()
        var order: [CXToolbarAction] = []
        for action in raw.compactMap(CXToolbarAction.init(rawValue:)) where seen.insert(action).inserted {
            order.append(action)
        }
        // Keep the switch within reach on upgrades, preserving the other tools' order.
        if seen.insert(.splitKeyboard).inserted { order.insert(.splitKeyboard, at: 0) }
        for action in CXToolbarAction.allCases where !seen.contains(action) {
            order.append(action)
        }
        return order
    }

    // MARK: Haptics

    /// Key tick intensity, 0...1; nil follows Settings › Keyboard › Strength as before.
    var hapticIntensity: Double? {
        get { (defaults?.object(forKey: Key.hapticIntensity) as? Double).map { min(1, max(0, $0)) } }
        nonmutating set {
            if let newValue { defaults?.set(min(1, max(0, newValue)), forKey: Key.hapticIntensity) }
            else { defaults?.removeObject(forKey: Key.hapticIntensity) }
        }
    }

    // MARK: Split keyboard (Duo)

    /// Folded (the cover screen). Automatic and Joined keep one keyboard; Split splits only
    /// where the cover is turned wide enough (`minimumSplitWidth`).
    var foldedMode: CXKeyboardSplitMode {
        get { defaults?.string(forKey: Key.foldedMode).flatMap(CXKeyboardSplitMode.init(rawValue:)) ?? .automatic }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Key.foldedMode) }
    }

    var joinsUnfoldedKeyboard: Bool {
        FullKeyboardSettings(defaults: defaults).joinsKeyboardWhenUnfolded
    }

    /// Unfolded (the inner screen). Automatic splits upright as Apple does; Split splits
    /// turned too; Joined never splits. Joined mirrors Labs › Join the keyboard when unfolded,
    /// so either switch reads the same.
    var unfoldedMode: CXKeyboardSplitMode {
        get {
            if let mode = defaults?.string(forKey: Key.unfoldedMode).flatMap(CXKeyboardSplitMode.init(rawValue:)) { return mode }
            return joinsUnfoldedKeyboard ? .joined : .automatic
        }
        nonmutating set {
            defaults?.set(newValue.rawValue, forKey: Key.unfoldedMode)
            FullKeyboardSettings(defaults: defaults).joinsKeyboardWhenUnfolded = newValue == .joined
        }
    }

    /// How far the split halves move in from the screen's sides toward the thumbs, 0...1:
    /// 0 is Apple's halves at the edges, 1 closes the middle to `SplitGeometry.minimumMiddle`.
    var thumbReach: Double {
        get { min(1, max(0, defaults?.object(forKey: Key.thumbReach) as? Double ?? 0)) }
        nonmutating set { defaults?.set(min(1, max(0, newValue)), forKey: Key.thumbReach) }
    }

    /// Whether the keyboard splits in `posture`, `orientation`, at `width` points.
    func splits(posture: KeyboardPosture, orientation: KeyboardOrientation, width: CGFloat) -> Bool {
        Self.splits(posture: posture, orientation: orientation, width: width, folded: foldedMode, unfolded: unfoldedMode)
    }

    nonisolated static func splits(
        posture: KeyboardPosture,
        orientation: KeyboardOrientation,
        width: CGFloat,
        folded: CXKeyboardSplitMode,
        unfolded: CXKeyboardSplitMode
    ) -> Bool {
        switch posture {
        case .phone:
            return false
        case .cover:
            return folded == .split && width >= minimumSplitWidth
        case .unfoldedWide, .unfoldedTall:
            switch unfolded {
            case .joined: return false
            case .automatic: return posture.splitsKeyboard && orientation == .portrait && width >= minimumSplitWidth
            case .split: return width >= minimumSplitWidth
            }
        }
    }
}

/// The values the layout reads while building keys, set by the keyboard from
/// `CXLayoutPreferences` on each settings sync (as `KeyboardFlicks.onPhone` is). Main-thread
/// writes only; the layout is built on the main thread.
nonisolated enum CXLayoutRuntime {
    /// Settings › Layout › Folded and Unfolded; Automatic keeps Apple's rule.
    nonisolated(unsafe) static var foldedMode: CXKeyboardSplitMode = .automatic
    nonisolated(unsafe) static var unfoldedMode: CXKeyboardSplitMode = .automatic
    /// 0...1, see `CXLayoutPreferences.thumbReach`.
    nonisolated(unsafe) static var thumbReach: CGFloat = 0

    /// How far each split half moves in from its side for `reach`, given the free middle
    /// between Apple's halves at the edges: never closer than `SplitGeometry.minimumMiddle`.
    /// Whether the layout splits: Apple's rule (unfolded upright, unless Labs joins it) when
    /// both modes are Automatic, so the keyboard is unchanged until a mode is picked.
    static func splits(posture: KeyboardPosture, orientation: KeyboardOrientation, width: CGFloat, joinsUnfolded: Bool) -> Bool {
        let unfolded: CXKeyboardSplitMode = joinsUnfolded ? .joined : unfoldedMode
        return CXLayoutPreferences.splits(
            posture: posture, orientation: orientation, width: width, folded: foldedMode, unfolded: unfolded
        )
    }

    static func thumbInset(reach: CGFloat, freeMiddle: CGFloat) -> CGFloat {
        let room = max(0, freeMiddle - SplitGeometry.minimumMiddle)
        return (room / 2 * min(1, max(0, reach))).rounded(.down)
    }
}
