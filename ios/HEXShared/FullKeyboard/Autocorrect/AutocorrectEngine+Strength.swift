import UIKit

/// Settings › Keyboard › Autocorrection strength (`CXCorrectionStrength`): what the strip
/// shows and what Space applies, on top of `cautiousReplacement`, which is Balanced as it
/// always was. The other strengths only decide whether that fix applies (Suggest only,
/// Conservative) or add one where it found none (Assertive); none of them loosens a
/// protection `cautiousReplacement` keeps.
@MainActor
extension AutocorrectEngine {
    /// The most a Conservative fix may cost on the keys (`singleEditKeyboardCost`) in a word
    /// nothing knows: one neighbouring key (0.65), two letters swapped (0.60), a letter added
    /// beside its own key (0.70) or an accent (0.15). A key farther off, or a letter dropped,
    /// is only offered.
    static let conservativeEditCost = 0.70
    /// Assertive's extra fixes: words this long or longer only.
    static let assertiveMinLength = 4
    /// The most an Assertive extra fix may cost on the keys: any single edit up to a key
    /// that isn't a neighbour (1.15). Balanced's dictionary path stops at 1.35 with its own
    /// rank penalty; this is a second chance for guesses that path or the decoder's margin
    /// turned down, so it needs a real word, the same first letter or a cheap edit.
    static let assertiveEditCost = 1.15

    /// Whether Conservative applies `fix` for `token`: your own text replacement, vocabulary
    /// spelling or learned fix; only capitals, accents, an apostrophe or a missed space
    /// ("dont" -> "don't", "iwant" -> "I want"); a slip on shift ("UpdTe" -> "Update"); English's table of unambiguous fixes; or one
    /// cheap slip (`conservativeEditCost`) in a word neither dictionary knows.
    func isHighConfidenceFix(_ fix: String, for token: String) -> Bool {
        if shortcut(for: token) == fix || vocabularyTerm(for: token) != nil { return true }
        if strayShiftFix(for: token) == fix { return true }
        let lower = token.lowercased()
        let fixed = fix.lowercased()
        func bare(_ text: String) -> String {
            TypingDecoder.withoutAccents(
                text.replacingOccurrences(of: "\u{2019}", with: "'")
                    .replacingOccurrences(of: "'", with: "")
                    .replacingOccurrences(of: " ", with: "")
            )
        }
        if bare(fixed) == bare(lower) { return true }
        if learning.typos[lower]?.lowercased() == fixed { return true }
        if language.usesEnglishFixes, Self.unambiguousFixes[lower]?.lowercased() == fixed { return true }
        guard !fix.contains(" "), !knowsAsTyped(token), workingPartner?.knowsAsTyped(token) != true,
              let cost = Self.singleEditKeyboardCost(
                  from: lower.replacingOccurrences(of: "'", with: ""), to: fixed.replacingOccurrences(of: "'", with: ""),
                  language: layoutLanguage, letters: layoutLetters
              ) else { return false }
        return cost <= Self.conservativeEditCost
    }

    /// Assertive's fix for a word Balanced leaves alone: four letters or more, letters only,
    /// in lowercase (or a capital at a sentence's start), that neither dictionary, the typing
    /// model nor your own words know, and no name. The decoder's near misses and readings
    /// come first, then the dictionary's guesses ranked by the keys; the first that is a
    /// lowercase dictionary word, one edit away (`assertiveEditCost`), and may be offered wins.
    func assertiveReplacement(for token: String) -> String? {
        guard isEnabled, hasWords, token.count >= Self.assertiveMinLength, token.allSatisfy(\.isLetter),
              !token.dropFirst().contains(where: \.isUppercase) else { return nil }
        let lower = token.lowercased()
        let before = beforeInput ?? ""
        let previous = Self.previousWord(before, token: token)
        if token.first?.isUppercase == true, !Self.startsSentence(before: before, token: token) { return nil }
        guard !Self.shorthandAllowlist.contains(lower), !knowsAsTyped(token), properNoun(for: token) == nil,
              workingPartner?.knowsAsTyped(token) != true,
              !offensiveWords.blocks(lower, allowSwearing: allowsSwearing, after: previous) else { return nil }
        if let model = contextModel ?? decoder?.model, model.language == language.rawValue, model.index(of: lower) != nil {
            return nil
        }
        var candidates: [String] = []
        if let decision = decoderDecision(for: token) {
            candidates += decision.nearMisses.map { stripSpelling(of: $0.text) }
            candidates += decision.readings.map { stripSpelling(of: $0.text) }
        }
        candidates += rankedGuesses(for: token)
        for raw in candidates {
            let candidate = raw.lowercased()
            guard candidate != lower, !raw.contains(" "), raw == candidate, candidate.allSatisfy(\.isLetter),
                  checker.isWordValid(candidate), mayOffer(raw, after: previous),
                  let cost = Self.singleEditKeyboardCost(from: lower, to: candidate, language: layoutLanguage, letters: layoutLetters),
                  cost <= Self.assertiveEditCost,
                  candidate.first == lower.first || cost <= Self.conservativeEditCost else { continue }
            return withoutAddedCapitals(cased(raw, typed: token), typed: token)
        }
        return nil
    }
}
