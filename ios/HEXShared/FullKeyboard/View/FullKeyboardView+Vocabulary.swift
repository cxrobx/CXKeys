import UIKit

enum CXSuggestionOffer: Equatable {
    case save(String)
    case hide(String)

    var notice: KeyboardStripNotice {
        switch self {
        case .save(let word):
            KeyboardStripNotice(title: "“\(word)”", detail: String(localized: "Never autocorrected"),
                                button: String(localized: "Add to vocabulary"), dismissible: true)
        case .hide(let word):
            KeyboardStripNotice(title: "“\(word)”", detail: String(localized: "Hide from suggestions?"),
                                button: String(localized: "Never suggest"), dismissible: true)
        }
    }
}

@MainActor
extension FullKeyboardView {
    /// Holding a literal keeps the original vocabulary action. Other words can be hidden
    /// without accepting them, editing the document or teaching the autocorrect engine.
    func offerVocabulary(_ suggestion: KeyboardSuggestion) {
        guard !isSensitiveClipboardField, TypingJournal.allows(field: engine.field, target: engine.target) else { return }
        var word = suggestion.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        switch suggestion.kind {
        case .keepLiteral:
            if let first = word.first, first.isUppercase, !word.dropFirst().contains(where: \.isUppercase),
               AutocorrectEngine.startsSentence(before: engine.target.documentContextBeforeInput ?? "", token: word) {
                word = first.lowercased() + word.dropFirst()
            }
            guard engine.autocorrect.vocabularyTerm(for: word) == nil,
                  CustomVocabularySettings().terms.count < CustomVocabularySettings.maxTermCount,
                  CustomVocabularySettings.sanitize([word]).count == 1 else { return }
            typingLog?.ui("vocabulary_offer")
            vocabularyOffer = .save(word)
        case .primary, .secondary, .nextWord, .swiped:
            guard CXHiddenSuggestions.normalized(word) != nil, !CXHiddenSuggestions.contains(word) else { return }
            vocabularyOffer = .hide(word)
        case .emoji, .revert:
            return
        }
        selectionFeedback()
        refreshStrip()
    }

    var vocabularyNotice: KeyboardStripNotice? { vocabularyOffer?.notice }

    func applySuggestionOffer(_ offer: CXSuggestionOffer) {
        guard vocabularyOffer == offer else { return }
        vocabularyOffer = nil
        defer { refreshStrip() }
        guard !isSensitiveClipboardField, TypingJournal.allows(field: engine.field, target: engine.target) else { return }
        switch offer {
        case .save(let word):
            typingLog?.ui("vocabulary_add")
            let settings = CustomVocabularySettings()
            let terms = CustomVocabularySettings.sanitize(settings.terms + [word])
            settings.terms = terms
            engine.autocorrect.setVocabulary(terms)
        case .hide(let word):
            CXHiddenSuggestions.hide(word)
        }
        engine.refreshSuggestions()
    }
}
