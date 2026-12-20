import UIKit

/// Phrase predictions (Settings › Keyboard, off by default; `CXPhraseModel`): the keys' side.
///
/// Learning: every edit of the keys shows `CXPhraseTracker` the text before the cursor
/// (`observePhraseEdit`, from `didEdit`), and words that stood are taught to `phraseStore`,
/// only while phrase predictions and Learn how I type are both on, in a field Learn how I type
/// may learn from (never a password, code, address or secure field). Only words the keys
/// started count (`notePhraseLocalStarts`): a paste, a dictation, a cursor move or another
/// field starts over, and text already in the field is read for context, never learned.
///
/// Offering: the strip's next words or the word being typed gain the phrase that most often
/// follows (`withPhrases`), in the right slot while a word is typed (never in place of what
/// you typed, a revert, or the autocorrection space applies) and in the centre between words.
/// Your vocabulary's phrases ("New York City", `CustomVocabularySettings`) are offered the same
/// way while phrase predictions are on, without learning. A phrase goes in only on a tap, with
/// its space; it never changes what space or a mark puts in.
@MainActor
extension FullKeyboardEngine {
    /// A field phrases may be offered and learned in.
    var phraseFieldAllows: Bool {
        field == .text && target.isSecureTextEntry != true
            && TypingJournal.allows(field: field, target: target)
    }

    /// Phrase predictions on and Learn how I type learning in this field.
    var phraseLearningAllowed: Bool {
        journal != nil && phraseStore.isEnabled && phraseFieldAllows
    }

    /// How many characters a phrase may show in one slot of the strip.
    var phraseCharacterBudget: Int {
        let width = layout.width - 2 * layout.horizontalInset
        return max(10, min(32, Int(width / 3 / 7.2)))
    }

    // MARK: - Learning

    /// The keys are about to type `text` after `before`: each word it starts is one of yours.
    func notePhraseLocalStarts(_ text: String, before: String?, source: String?) {
        guard source != "emoji_shortcode", text.contains(where: \.isLetter), phraseLearningAllowed else { return }
        var prefix = String((before ?? "").suffix(CXPhraseTracker.anchorLength + 16))
        var previous = prefix.last
        for character in SmartPunctuation.plain(text) {
            if character.isLetter, previous.map({ !CXPhraseModel.isWordCharacter($0) }) ?? true {
                phraseTracker.noteLocalStart(before: prefix)
            }
            prefix.append(character)
            previous = character
        }
    }

    /// After each of the keys' edits: teaches what now stood.
    func observePhraseEdit() {
        guard phraseLearningAllowed else {
            if phraseTracker.isActive { phraseTracker.reset() }
            return
        }
        let context = typingContext ?? ""
        // A swipe types its word straight into the field (`insertSwipedWord`).
        if let swiped = swipedWord, !swiped.word.isEmpty, context.hasSuffix(swiped.word) {
            phraseTracker.noteLocalStart(before: String(context.dropLast(swiped.word.count)))
        }
        let windows = phraseTracker.observe(context)
        if !windows.isEmpty { phraseStore.learn(windows, language: autocorrect.language.rawValue) }
    }

    /// The text changed by something other than the keys. An emptied field right after the
    /// keys' last edit is a message sent: its last word and the one being typed stood.
    func phraseHostChanged() {
        defer { phraseTracker.reset() }
        guard phraseTracker.isActive, phraseLearningAllowed, target.hasText == false,
              (textBefore ?? "").isEmpty, (target.documentContextAfterInput ?? "").isEmpty else { return }
        let windows = phraseTracker.finishSent()
        if !windows.isEmpty { phraseStore.learn(windows, language: autocorrect.language.rawValue) }
    }

    // MARK: - Offering

    /// `base` (the strip's words for `before`) with the phrase that most often follows, when
    /// there is one: personal (learned) or from your vocabulary.
    func withPhrases(_ base: [KeyboardSuggestion], before: String?, capitalizes: Bool) -> [KeyboardSuggestion] {
        offeredPhrases = []
        guard !isSwiping, swipedWord == nil, phraseStore.isEnabled, phraseFieldAllows,
              let parsed = CXPhraseModel.context(before: before ?? "") else { return base }
        let (context, token) = parsed
        let atBoundary = token == nil
        if atBoundary {
            guard base.allSatisfy({ $0.kind == .nextWord }) else { return base }
        } else {
            guard base.first?.kind == .keepLiteral, !base.contains(where: { $0.kind == .revert }) else { return base }
        }
        let words = vocabularyPhrase(context: context, token: token)
            ?? (learning != nil
                ? phraseStore.predict(context: context, prefix: token, language: autocorrect.language.rawValue)
                : nil)
        guard let words, let phrase = presentedPhrase(words, context: context, token: token, capitalizes: capitalizes)
        else { return base }
        let same: (KeyboardSuggestion) -> Bool = { $0.replacement.caseInsensitiveCompare(phrase) == .orderedSame }
        if atBoundary {
            var out = base.filter { !same($0) }
            out.insert(KeyboardSuggestion(displayText: phrase, replacement: phrase, kind: .nextWord), at: min(1, out.count))
            offeredPhrases = [phrase]
            return Array(out.prefix(3))
        }
        // While a word is typed: what you typed and the centre stay; the phrase takes the right slot.
        var out = Array(base.prefix(2))
        if out.count == 2, same(out[1]), !out[1].willAutoReplace { out.removeLast() }
        guard !out.contains(where: same) else { return base }
        out.append(KeyboardSuggestion(displayText: phrase, replacement: phrase, kind: .secondary))
        offeredPhrases = [phrase]
        return out
    }

    /// Whether `suggestion` is a phrase of several words the strip offered (`withPhrases`).
    func isPhrasePick(_ suggestion: KeyboardSuggestion) -> Bool {
        suggestion.replacement.contains(" ") && offeredPhrases.contains(suggestion.replacement)
    }

    /// `words` cased as they'd go in, fitted to a slot, and allowed by your filters; nil when
    /// nothing is left that the strip doesn't offer already.
    private func presentedPhrase(_ words: [String], context: [String], token: String?, capitalizes: Bool) -> String? {
        var words = phraseCased(words, token: token, capitalizes: capitalizes)
        var previous = context.last.flatMap { $0 == CXPhraseModel.sentenceStart ? nil : $0.lowercased() }
        for (index, word) in words.enumerated() {
            guard autocorrect.mayOffer(word, after: previous) else {
                words = Array(words.prefix(index))
                break
            }
            previous = word.lowercased()
        }
        let budget = phraseCharacterBudget
        while words.count > 1, words.joined(separator: " ").count > budget { words.removeLast() }
        guard let first = words.first else { return nil }
        if let token, words.count == 1, first.caseInsensitiveCompare(token) == .orderedSame { return nil }
        return words.joined(separator: " ")
    }

    /// Capitals as the strip's other words get them: like the word typed so far, else as
    /// shift would put them in (Auto-capitalization), or all in capitals with caps lock.
    private func phraseCased(_ words: [String], token: String?, capitalizes: Bool) -> [String] {
        func capitalized(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }
        if shift.state == .locked { return words.map { $0.uppercased() } }
        if let token {
            if token.count >= 2, token == token.uppercased(), token != token.lowercased() {
                return words.map { $0.uppercased() }
            }
            if token.first?.isUppercase == true, let first = words.first {
                return [capitalized(first)] + words.dropFirst()
            }
            return words
        }
        guard autocorrect.addsCapitals else { return words }
        switch autoCapitalizationMode {
        case .allCharacters: return words.map { $0.uppercased() }
        case .words: return words.map(capitalized)
        default:
            guard capitalizes, let first = words.first else { return words }
            return [capitalized(first)] + words.dropFirst()
        }
    }

    /// The rest of a phrase in your vocabulary whose first words were just typed ("new york "
    /// offers "City", "new york c" offers it too), spelled as you added it; the longest match.
    func vocabularyPhrase(context: [String], token: String?) -> [String]? {
        let previous = context.filter { $0 != CXPhraseModel.sentenceStart }.map { $0.lowercased() }
        guard !previous.isEmpty else { return nil }
        var best: [String]?
        var bestMatched = 0
        for term in autocorrect.vocabulary where term.contains(" ") {
            let parts = term.split(separator: " ").map(String.init)
            let lower = parts.map { $0.lowercased() }
            guard parts.count >= 2 else { continue }
            for matched in stride(from: min(parts.count - 1, previous.count), through: 1, by: -1) {
                guard Array(previous.suffix(matched)) == Array(lower.prefix(matched)) else { continue }
                if let token {
                    let typed = token.lowercased()
                    guard lower[matched].hasPrefix(typed), lower[matched] != typed || matched < parts.count - 1 else { continue }
                }
                if matched > bestMatched {
                    best = Array(parts[matched...])
                    bestMatched = matched
                }
                break
            }
        }
        return best
    }

    // MARK: - Hidden suggestions

    /// The strip without words you chose to hide (`CXHiddenSuggestions`): what you typed, a
    /// revert, an emoji, the word a swipe just put in and the autocorrection space applies
    /// always stay, so a slot never offers something other than what its tap does.
    func withoutHiddenSuggestions(_ suggestions: [KeyboardSuggestion]) -> [KeyboardSuggestion] {
        guard !CXHiddenSuggestions.isEmpty else { return suggestions }
        let swiped = swipedWord?.word
        let filtered = suggestions.filter { suggestion in
            switch suggestion.kind {
            case .keepLiteral, .revert, .emoji: return true
            case .swiped where suggestion.replacement == swiped: return true
            default:
                if suggestion.willAutoReplace { return true }
                return !CXHiddenSuggestions.contains(suggestion.replacement)
            }
        }
        if filtered.count != suggestions.count {
            offeredPhrases = offeredPhrases.filter { phrase in filtered.contains { $0.replacement == phrase } }
        }
        return filtered
    }
}
