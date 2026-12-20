import Foundation

/// Words and phrases you told the keyboard never to suggest (the strip's hold menu, Settings ›
/// Keyboard › Hidden suggestions). A hidden word is never offered in the strip, as a next
/// word or completion, never put in by autocorrect, and never read by Spatial autocorrect;
/// typed in full it stays as you typed it. Your own text replacements and vocabulary
/// spellings still apply: they are yours, set elsewhere.
///
/// Entries match whatever their capitals, curly or straight apostrophes and spacing. A phrase
/// is hidden whole, and a suggestion holding a hidden word anywhere ("on my way" with "way"
/// hidden) is hidden too.
///
/// Every read is from memory (`CXCorrectionStore`), safe on any thread. A worker that must not
/// take the lock per word takes a `snapshot` on the main actor instead.
nonisolated enum CXHiddenSuggestions {
    /// The hidden entries as they compare: lowercased, straight apostrophes, single spaces,
    /// no surrounding quotes. Sendable, so a background search can carry it.
    struct Snapshot: Sendable, Equatable {
        let entries: Set<String>
        static let empty = Snapshot(entries: [])
        var isEmpty: Bool { entries.isEmpty }
        func contains(_ text: String) -> Bool { CXHiddenSuggestions.matches(text, in: entries) }
    }

    /// Whether `text` is hidden, or holds a hidden word.
    static func contains(_ text: String) -> Bool {
        matches(text, in: CXCorrectionStore.hiddenSet)
    }

    /// Hides `text` (a word or a short phrase). Empty text, or longer than
    /// `CXCorrectionStore.maxLength`, is ignored.
    static func hide(_ text: String) {
        guard let entry = normalized(text) else { return }
        CXCorrectionStore.updateHidden { entries in
            entries.removeAll { $0 == entry }
            entries.append(entry)
        }
    }

    /// Offers `text` again. Matches as `hide` does, so "Don’t" restores "don't".
    static func restore(_ text: String) {
        guard let entry = normalized(text) else { return }
        CXCorrectionStore.updateHidden { $0.removeAll { $0 == entry } }
    }

    static func restoreAll() {
        CXCorrectionStore.updateHidden { $0.removeAll() }
    }

    /// The hidden entries for Settings, alphabetical.
    static var words: [String] {
        CXCorrectionStore.hiddenEntries.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static var isEmpty: Bool { CXCorrectionStore.hiddenSet.isEmpty }

    /// The entries now, for a background search. Take it on the main actor with the rest of
    /// the search's inputs.
    static var snapshot: Snapshot { Snapshot(entries: CXCorrectionStore.hiddenSet) }

    /// Bumped when the hidden list or the strength changes: a cache built from either (the
    /// decoder's never-suggest set, Swipe typing's lists) rebuilds when it moves.
    static var generation: UInt64 { CXCorrectionStore.generation }

    /// Reads the App Group again (the keyboard as it appears). Same as `CXCorrectionStrength.reload()`.
    static func reload() {
        CXCorrectionStore.reload()
    }

    // MARK: - Matching

    private static let quotes = CharacterSet(charactersIn: "\"\u{201C}\u{201D}\u{00AB}\u{00BB}")

    /// `text` as entries compare, or nil when it is empty or too long.
    static func normalized(_ text: String) -> String? {
        let straight = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .trimmingCharacters(in: quotes.union(.whitespacesAndNewlines))
        let entry = straight.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard !entry.isEmpty, entry.count <= CXCorrectionStore.maxLength else { return nil }
        return entry
    }

    private static let edgePunctuation = CharacterSet.punctuationCharacters.union(.symbols)

    /// Whether `text`, or any word in it, is in `entries`.
    static func matches(_ text: String, in entries: Set<String>) -> Bool {
        guard !entries.isEmpty else { return false }
        if entries.contains(text) { return true }
        guard let entry = normalized(text) else { return false }
        if entries.contains(entry) { return true }
        let words = entry.split(separator: " ")
        for word in words {
            let raw = String(word)
            if words.count > 1, entries.contains(raw) { return true }
            let bare = raw.trimmingCharacters(in: edgePunctuation)
            if !bare.isEmpty, bare != raw, entries.contains(bare) { return true }
            if bare.contains("-") {
                for part in bare.split(separator: "-") where entries.contains(String(part)) { return true }
            }
        }
        return false
    }
}
