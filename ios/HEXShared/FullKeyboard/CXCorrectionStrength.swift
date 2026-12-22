import Foundation

/// Settings › Keyboard › Autocorrection strength: how readily Space changes a word you typed.
/// Balanced, the default, is the keyboard as it always was. Every strength keeps the same
/// protections: your text replacements, words you kept, real words (never rewritten by the
/// dictionary), names, ALL-CAPS and camelCase terms (a lone slip on shift, "UpdTe", is no term), and the never-suggest lists.
nonisolated enum CXCorrectionStrength: String, CaseIterable, Identifiable, Sendable {
    /// Space changes nothing; fixes still show in the strip to tap. Your text replacements
    /// still apply, as Apple's keyboard applies them with Auto-Correction off.
    case suggestOnly
    /// Space applies only sure fixes: a contraction or capital ("dont" -> "don't", "i" -> "I"),
    /// an accent, a learned fix, a vocabulary spelling, a missed space, or one neighbouring
    /// key or swapped pair in a word no dictionary knows. Anything else is offered, not applied.
    case conservative
    /// The keyboard's own judgement, unchanged.
    case balanced
    /// Balanced, and also fixes a word of four letters or more that nothing knows when the
    /// strip's best guess is a near miss: a farther key, a letter added or dropped. Never a
    /// real word, a name, a term in capitals or one with digits.
    case assertive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .suggestOnly: String(localized: "Suggest only")
        case .conservative: String(localized: "Conservative")
        case .balanced: String(localized: "Balanced")
        case .assertive: String(localized: "Assertive")
        }
    }

    /// One line for Settings, under the picker.
    var detail: String {
        switch self {
        case .suggestOnly: String(localized: "Tap a suggestion to correct a word. Your shortcuts still expand.")
        case .conservative: String(localized: "Space fixes only sure typos. Other fixes show in the bar.")
        case .balanced: String(localized: "Space applies the keyboard’s usual corrections.")
        case .assertive: String(localized: "Space also fixes near misses in words no dictionary knows.")
        }
    }

    /// The chosen strength, from memory (no disk read). Setting it stores it in the App Group
    /// and tells every keyboard process.
    static var current: CXCorrectionStrength {
        get { CXCorrectionStore.strength }
        set { CXCorrectionStore.setStrength(newValue) }
    }

    /// Reads the App Group again (the keyboard as it appears). Same as `CXHiddenSuggestions.reload()`.
    static func reload() {
        CXCorrectionStore.reload()
    }

    /// Whether the keyboard may change a word by itself later (the word before, revised at the
    /// next word; a neural repair). Off only for Suggest only.
    var revisesWords: Bool { self != .suggestOnly }
}
