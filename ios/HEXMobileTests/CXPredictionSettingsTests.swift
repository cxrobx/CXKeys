import UIKit
import XCTest
@testable import HEX

@MainActor
final class CXPredictionSettingsTests: XCTestCase {
    private func suggestion(_ kind: KeyboardSuggestion.Kind) -> KeyboardSuggestion {
        KeyboardSuggestion(displayText: "xylofern", replacement: "xylofern", kind: kind)
    }

    func testLongPressRequiresConfirmationAndNeverEditsTheDocument() async {
        let old = CXCorrectionStore.useDefaults(nil)
        defer { CXCorrectionStore.useDefaults(old) }
        let target = FixtureTextTarget(text: "xylof")
        let view = FullKeyboardView(model: KeyboardViewModel(), target: target)
        for kind: KeyboardSuggestion.Kind in [.primary(autoReplace: true), .secondary, .nextWord, .swiped] {
            view.offerVocabulary(suggestion(kind))
            XCTAssertEqual(view.vocabularyOffer, .hide("xylofern"))
            XCTAssertFalse(CXHiddenSuggestions.contains("xylofern"))
            view.dismissStripNotice()
            XCTAssertNil(view.vocabularyOffer)
            view.applySuggestionOffer(.hide("xylofern"))
            XCTAssertTrue(CXHiddenSuggestions.isEmpty)
        }
        view.offerVocabulary(suggestion(.secondary))
        view.applySuggestionOffer(.hide("xylofern"))
        XCTAssertTrue(CXHiddenSuggestions.contains("Xylofern"))
        XCTAssertNil(view.vocabularyNotice)
        XCTAssertEqual(target.text, "xylof")
        CXHiddenSuggestions.restore("xylofern")
        XCTAssertTrue(CXHiddenSuggestions.isEmpty)
    }

    func testDeletingLearningClearsPendingPatternsAndKeepsManualChoices() async throws {
        let suite = "CXDeleteTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let saved = CXCorrectionStore.useDefaults(defaults)
        defer {
            CXCorrectionStore.useDefaults(saved)
            defaults.removePersistentDomain(forName: suite)
        }
        let store = CXPhraseStore(defaults: defaults)
        store.preferences.isEnabled = true
        store.learn([["see", "you"]], language: "en")
        store.flush()
        XCTAssertTrue(store.preferences.hasHistory)
        XCTAssertEqual(store.preferences.count, 0)
        store.learn([["see", "you"]], language: "en")
        XCTAssertGreaterThan(store.patternCount, 0)
        CXHiddenSuggestions.hide("invisible")
        CustomVocabularySettings(defaults: defaults).terms = ["SwiftUI"]
        TypingJournal.delete(in: nil, settings: TypingJournalSettings(defaults: defaults))
        store.flush()
        XCTAssertFalse(store.preferences.hasHistory)
        XCTAssertEqual(store.patternCount, 0)
        XCTAssertTrue(CXHiddenSuggestions.contains("invisible"))
        XCTAssertEqual(CustomVocabularySettings(defaults: defaults).terms, ["SwiftUI"])
    }

    func testLiteralSaveAndSensitiveFields() async {
        let target = FixtureTextTarget(text: "xylofern")
        let view = FullKeyboardView(model: KeyboardViewModel(), target: target)
        view.offerVocabulary(suggestion(.keepLiteral))
        XCTAssertEqual(view.vocabularyOffer, .save("xylofern"))
        view.dismissStripNotice()
        for kind: KeyboardSuggestion.Kind in [.emoji, .revert] {
            view.offerVocabulary(suggestion(kind))
            XCTAssertNil(view.vocabularyNotice)
        }
        target.isSecureTextEntry = true
        view.offerVocabulary(suggestion(.nextWord))
        XCTAssertNil(view.vocabularyNotice)
        target.isSecureTextEntry = false
        target.textContentType = .emailAddress
        view.offerVocabulary(suggestion(.keepLiteral))
        XCTAssertNil(view.vocabularyNotice)
    }

    func testVocabularyReviewRequiresRepeatedDeliberateEdits() async {
        let typed = TypingJournalCorrection(kind: .retyped, typed: "GitHib", final: "GitHub", at: 0)
        let automatic = TypingJournalCorrection(kind: .autocorrected, typed: "teh", final: "the", at: 0)
        let changedMind = TypingJournalCorrection(kind: .retyped, typed: "Sunda", final: "Saturday", at: 0)
        var snapshot = TypingJournalSnapshot(corrections: [typed, automatic, automatic, changedMind, changedMind])
        func candidates(saved: [String] = [], hidden: String = "") -> [String] {
            CXVocabularyReview.candidates(snapshot: snapshot, saved: saved, disabled: [],
                                          perLanguage: false, hidden: { $0 == hidden })
        }
        XCTAssertEqual(candidates(), [])
        snapshot.corrections.append(typed)
        XCTAssertEqual(candidates(), ["GitHub"])
        XCTAssertEqual(candidates(saved: ["github"]), [])
        XCTAssertEqual(candidates(hidden: "GitHub"), [])
    }

    func testDisabledDictationFixDoesNotBecomeAVocabularyCandidate() async throws {
        let fix = TypingJournalDictationFix(kind: .substituted, heard: "git hub", inserted: "git hub",
            meant: "GitHub", count: 4, contradictions: 0, before: nil, after: nil, lastAt: 1)
        let snapshot = TypingJournalSnapshot(dictationFixes: [fix])
        let id = try XCTUnwrap(snapshot.learnedDictationFixes.first?.id)
        func candidates(_ disabled: Set<String>) -> [String] {
            CXVocabularyReview.candidates(snapshot: snapshot, saved: [], disabled: disabled,
                                          perLanguage: true, hidden: { _ in false })
        }
        XCTAssertEqual(candidates([]), ["GitHub"])
        XCTAssertEqual(candidates([id]), [])
    }
}
