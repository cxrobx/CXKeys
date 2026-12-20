import UIKit
import XCTest
@testable import HEX

/// Autocorrection strength (`CXCorrectionStrength`) and hidden suggestions
/// (`CXHiddenSuggestions`): what Space applies and the strip offers at each strength, the
/// protections no strength loosens, and the never-suggest list's matching and storage.
/// Every test runs against its own defaults suite, never the App Group.
@MainActor
final class CXCorrectionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var previousDefaults: UserDefaults?

    override func setUp() async throws {
        suiteName = "CXCorrectionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        previousDefaults = CXCorrectionStore.useDefaults(defaults)
    }

    override func tearDown() async throws {
        CXCorrectionStore.useDefaults(previousDefaults)
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Fixtures

    /// A deterministic dictionary: `UITextChecker`'s answers vary between iOS versions.
    private final class StubChecker: TextChecking {
        var valid: Set<String> = []
        var guessTable: [String: [String]] = [:]
        var completionTable: [String: [String]] = [:]
        func isWordValid(_ word: String) -> Bool { valid.contains(word.lowercased()) }
        func guesses(for word: String) -> [String] { guessTable[word.lowercased()] ?? [] }
        func completions(for prefix: String) -> [String] { completionTable[prefix.lowercased()] ?? [] }
    }

    /// "wprd": one neighbouring key from "word" (0.65), the dictionary's first guess.
    /// "wzrd": a far key from "word" (1.15), first guess: Balanced fixes it, Conservative offers it.
    /// "wxrd": the same far key, but "word" is only the fourth guess, past Balanced's rank
    /// penalty (1.15 + 3 × 0.08 > 1.35): only Assertive fixes it.
    /// "ward": a real word whose guesses include "word". "wxd": like "wxrd", three letters.
    private func engine(_ configure: (StubChecker) -> Void = { _ in }) -> AutocorrectEngine {
        let checker = StubChecker()
        checker.valid = ["word", "work", "world", "ward", "the", "a", "on", "my", "way"]
        checker.guessTable = [
            "wprd": ["word"],
            "wzrd": ["word"],
            "wxrd": ["w1rd", "w2rd", "w3rd", "word"],
            "ward": ["w1rd", "w2rd", "w3rd", "word"],
            "wxd": ["w1d", "w2d", "w3d", "wod"],
        ]
        checker.completionTable = ["wo": ["word", "work", "world"]]
        configure(checker)
        let store = LearnedWordsStore(defaults: defaults)
        return AutocorrectEngine(checker: checker, learnedWords: store)
    }

    private func fix(_ engine: AutocorrectEngine, _ typed: String) -> String? {
        engine.replacementOnSpace(beforeInput: typed, field: .text, autocorrectionType: .default)?.replacement
    }

    private func strip(_ engine: AutocorrectEngine, _ typed: String) -> [KeyboardSuggestion] {
        engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default)
    }

    private func primary(_ engine: AutocorrectEngine, _ typed: String) -> KeyboardSuggestion? {
        strip(engine, typed).first { if case .primary = $0.kind { true } else { false } }
    }

    // MARK: - Strength

    func testBalancedIsTheDefaultAndActsAsBefore() {
        XCTAssertEqual(CXCorrectionStrength.current, .balanced)
        XCTAssertNil(defaults.object(forKey: CXCorrectionStore.strengthKey), "the default stores nothing")
        let engine = engine()
        XCTAssertEqual(fix(engine, "wprd"), "word")
        XCTAssertEqual(fix(engine, "wzrd"), "word")
        XCTAssertEqual(fix(engine, "dont"), "don't")
        XCTAssertNil(fix(engine, "wxrd"), "past the dictionary path's bound")
        XCTAssertNil(fix(engine, "ward"), "a real word is never rewritten")
        XCTAssertEqual(primary(engine, "wprd")?.willAutoReplace, true)
        XCTAssertEqual(engine.replacementBeforeSlash(beforeInput: "teh", field: .text, autocorrectionType: .default)?.replacement, "the")
    }

    func testSuggestOnlyNeverChangesAWordButStillOffersTheFix() {
        CXCorrectionStrength.current = .suggestOnly
        let engine = engine()
        engine.loadLexiconEntries([("omw", "On my way!")])
        for typed in ["wprd", "wzrd", "dont"] {
            XCTAssertNil(fix(engine, typed), "\(typed) stays as typed")
        }
        XCTAssertNil(engine.lastFixLanguage)
        let offered = primary(engine, "wprd")
        XCTAssertEqual(offered?.replacement, "word", "still first in the strip")
        XCTAssertEqual(offered?.willAutoReplace, false, "but not highlighted for Space")
        XCTAssertEqual(primary(engine, "dont")?.replacement, "don't")
        XCTAssertEqual(primary(engine, "dont")?.willAutoReplace, false)
        XCTAssertEqual(fix(engine, "omw"), "On my way!", "your text replacements still apply")
        XCTAssertNil(engine.replacementBeforeSlash(beforeInput: "teh", field: .text, autocorrectionType: .default))
        XCTAssertFalse(CXCorrectionStrength.suggestOnly.revisesWords)
    }

    func testConservativeAppliesOnlySureFixes() {
        CXCorrectionStrength.current = .conservative
        let engine = engine()
        XCTAssertEqual(fix(engine, "wprd"), "word", "one neighbouring key")
        XCTAssertEqual(fix(engine, "dont"), "don't", "a missing apostrophe")
        XCTAssertEqual(fix(engine, "i"), "I", "a capital")
        XCTAssertNil(fix(engine, "wzrd"), "a far key is offered, not applied")
        let offered = primary(engine, "wzrd")
        XCTAssertEqual(offered?.replacement, "word")
        XCTAssertEqual(offered?.willAutoReplace, false)
        XCTAssertNil(fix(engine, "ward"))
    }

    func testConservativeHighConfidenceRules() {
        let engine = engine()
        XCTAssertTrue(engine.isHighConfidenceFix("don't", for: "dont"))
        XCTAssertTrue(engine.isHighConfidenceFix("I want", for: "iwant"), "a missed space")
        XCTAssertTrue(engine.isHighConfidenceFix("café", for: "cafe"), "an accent")
        XCTAssertTrue(engine.isHighConfidenceFix("the", for: "teh"), "the unambiguous table")
        XCTAssertTrue(engine.isHighConfidenceFix("word", for: "wprd"))
        XCTAssertTrue(engine.isHighConfidenceFix("word", for: "wrod"), "two letters swapped")
        XCTAssertFalse(engine.isHighConfidenceFix("word", for: "wzrd"), "a far key")
        XCTAssertFalse(engine.isHighConfidenceFix("word", for: "ward"), "a real word you typed")
    }

    func testAssertiveFixesNearMissesBalancedLeaves() {
        CXCorrectionStrength.current = .assertive
        let engine = engine()
        XCTAssertEqual(fix(engine, "wxrd"), "word")
        XCTAssertEqual(primary(engine, "wxrd")?.willAutoReplace, true)
        XCTAssertEqual(engine.lastFixLanguage, .english)
        XCTAssertEqual(fix(engine, "wprd"), "word", "Balanced's fixes still apply")
        XCTAssertEqual(
            engine.replacementOnSpace(beforeInput: "Hi. Wxrd", field: .text, autocorrectionType: .default)?.replacement, "Word",
            "a capital at a sentence's start is the sentence's"
        )
    }

    func testAssertiveKeepsTheProtections() {
        CXCorrectionStrength.current = .assertive
        let engine = engine()
        XCTAssertNil(fix(engine, "ward"), "a real word")
        XCTAssertNil(fix(engine, "WXRD"), "a term in capitals")
        XCTAssertNil(fix(engine, "wXrd"), "a mixed-case term")
        XCTAssertNil(fix(engine, "wxd"), "shorter than four letters")
        XCTAssertNil(
            engine.replacementOnSpace(beforeInput: "hi Wxrd", field: .text, autocorrectionType: .default),
            "a capital mid-sentence is a name"
        )
        XCTAssertNil(fix(engine, "brb"), "chat shorthand")
        engine.loadLexiconEntries([("wxrd", "wxrd")])
        XCTAssertNil(fix(engine, "wxrd"), "your own word")
        engine.loadLexiconEntries([])
        engine.suppressAndKeep("wxrd")
        XCTAssertNil(fix(engine, "wxrd"), "a word you kept")
    }

    func testAssertiveNeverCorrectsIntoAHiddenWord() {
        CXCorrectionStrength.current = .assertive
        CXHiddenSuggestions.hide("word")
        XCTAssertNil(fix(engine(), "wxrd"))
    }

    func testStrengthPersistsAndReloads() {
        CXCorrectionStrength.current = .assertive
        XCTAssertEqual(defaults.string(forKey: CXCorrectionStore.strengthKey), "assertive")
        CXCorrectionStore.useDefaults(defaults)
        XCTAssertEqual(CXCorrectionStrength.current, .assertive, "read back from the store")
        // Another process (the app's Settings) writes; the keyboard reloads as it appears.
        defaults.set("conservative", forKey: CXCorrectionStore.strengthKey)
        CXCorrectionStrength.reload()
        XCTAssertEqual(CXCorrectionStrength.current, .conservative)
        defaults.set("nonsense", forKey: CXCorrectionStore.strengthKey)
        CXHiddenSuggestions.reload()
        XCTAssertEqual(CXCorrectionStrength.current, .balanced, "an unknown value is the default")
        CXCorrectionStrength.current = .balanced
        XCTAssertNil(defaults.object(forKey: CXCorrectionStore.strengthKey))
    }

    func testStrengthCasesForSettings() {
        XCTAssertEqual(CXCorrectionStrength.allCases, [.suggestOnly, .conservative, .balanced, .assertive])
        XCTAssertEqual(Set(CXCorrectionStrength.allCases.map(\.id)).count, 4)
        XCTAssertTrue(CXCorrectionStrength.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
    }

    // MARK: - Hidden suggestions

    func testHiddenMatchingIgnoresCaseApostrophesQuotesAndSpacing() {
        CXHiddenSuggestions.hide("  Don’t ")
        CXHiddenSuggestions.hide("“On my  way!”")
        XCTAssertTrue(CXHiddenSuggestions.contains("don't"))
        XCTAssertTrue(CXHiddenSuggestions.contains("DON’T"))
        XCTAssertTrue(CXHiddenSuggestions.contains("on my way!"))
        XCTAssertFalse(CXHiddenSuggestions.contains("on"), "a phrase hides itself, not its words")
        XCTAssertEqual(CXHiddenSuggestions.words, ["don't", "on my way!"])
    }

    func testAHiddenWordHidesSuggestionsThatHoldIt() {
        CXHiddenSuggestions.hide("way")
        XCTAssertTrue(CXHiddenSuggestions.contains("Way"))
        XCTAssertTrue(CXHiddenSuggestions.contains("no way"))
        XCTAssertTrue(CXHiddenSuggestions.contains("way,"))
        XCTAssertTrue(CXHiddenSuggestions.contains("give-way"))
        XCTAssertFalse(CXHiddenSuggestions.contains("wayward"), "words, not letters")
        XCTAssertFalse(CXHiddenSuggestions.contains("always"))
    }

    func testHideRestoreAndRestoreAll() {
        CXHiddenSuggestions.hide("word")
        CXHiddenSuggestions.hide("Word")
        XCTAssertEqual(CXHiddenSuggestions.words, ["word"], "no duplicates")
        CXHiddenSuggestions.hide("")
        CXHiddenSuggestions.hide(String(repeating: "a", count: CXCorrectionStore.maxLength + 1))
        XCTAssertEqual(CXHiddenSuggestions.words, ["word"], "empty and overlong text is ignored")
        CXHiddenSuggestions.hide("work")
        CXHiddenSuggestions.restore("WORD")
        XCTAssertEqual(CXHiddenSuggestions.words, ["work"])
        CXHiddenSuggestions.restoreAll()
        XCTAssertTrue(CXHiddenSuggestions.words.isEmpty)
        XCTAssertNil(defaults.object(forKey: CXCorrectionStore.hiddenKey), "an empty list stores nothing")
    }

    func testHiddenListPersistsCapsAndReloads() {
        CXHiddenSuggestions.hide("word")
        XCTAssertEqual(defaults.stringArray(forKey: CXCorrectionStore.hiddenKey), ["word"])
        CXCorrectionStore.useDefaults(defaults)
        XCTAssertTrue(CXHiddenSuggestions.contains("word"), "read back from the store")
        defaults.set(["Work", "work", "  "], forKey: CXCorrectionStore.hiddenKey)
        XCTAssertTrue(CXHiddenSuggestions.contains("word"), "memory until a reload: no disk read per word")
        CXHiddenSuggestions.reload()
        XCTAssertEqual(CXHiddenSuggestions.words, ["work"])
        // Past the cap, the oldest go first: on reading, and on hiding one more.
        defaults.set((0..<(CXCorrectionStore.maxHidden + 3)).map { "w\($0)" }, forKey: CXCorrectionStore.hiddenKey)
        CXHiddenSuggestions.reload()
        XCTAssertEqual(CXCorrectionStore.hiddenEntries.count, CXCorrectionStore.maxHidden)
        XCTAssertFalse(CXHiddenSuggestions.contains("w2"))
        XCTAssertTrue(CXHiddenSuggestions.contains("w3"))
        CXHiddenSuggestions.hide("newest")
        XCTAssertEqual(CXCorrectionStore.hiddenEntries.count, CXCorrectionStore.maxHidden)
        XCTAssertFalse(CXHiddenSuggestions.contains("w3"))
        XCTAssertEqual(CXCorrectionStore.hiddenEntries.last, "newest")
    }

    func testHidingASureFixPreventsAutomaticExpansion() {
        let engine = engine()
        XCTAssertEqual(fix(engine, "dont"), "don't")
        CXHiddenSuggestions.hide("don’t")
        XCTAssertNil(fix(engine, "dont"))
        XCTAssertFalse(strip(engine, "dont").contains(where: { $0.willAutoReplace }))
    }

    func testAHiddenWordIsNeverACorrection() {
        let engine = engine()
        XCTAssertEqual(fix(engine, "wprd"), "word")
        CXHiddenSuggestions.hide("word")
        XCTAssertNil(fix(engine, "wprd"))
        XCTAssertFalse(strip(engine, "wprd").contains { $0.replacement.caseInsensitiveCompare("word") == .orderedSame })
        CXHiddenSuggestions.restore("word")
        XCTAssertEqual(fix(engine, "wprd"), "word", "offered again")
    }

    func testAHiddenWordIsNeverACompletionOrPrediction() {
        let engine = engine()
        XCTAssertTrue(strip(engine, "wo").contains { $0.replacement == "word" })
        CXHiddenSuggestions.hide("word")
        let slots = strip(engine, "wo")
        XCTAssertFalse(slots.contains { $0.replacement == "word" })
        XCTAssertTrue(slots.contains { $0.replacement == "work" }, "the next completion takes its place")
        XCTAssertTrue(strip(engine, "").contains { $0.replacement == "the" })
        CXHiddenSuggestions.hide("the")
        XCTAssertFalse(strip(engine, "").contains { $0.replacement.lowercased() == "the" }, "nor a first word")
    }

    func testHiddenOverridesYourOwnWordsInTheStrip() {
        let engine = engine()
        engine.loadLexiconEntries([("Wordsworth", "Wordsworth")])
        XCTAssertTrue(engine.mayOffer("Wordsworth"))
        CXHiddenSuggestions.hide("wordsworth")
        XCTAssertFalse(engine.mayOffer("Wordsworth"))
        XCTAssertFalse(strip(engine, "Wor").contains { $0.replacement == "Wordsworth" })
    }

    func testTheWorkerAndTheDecoderSeeHiddenWords() {
        let engine = engine()
        let revision = engine.ownWordsRevision
        CXHiddenSuggestions.hide("word")
        XCTAssertNotEqual(engine.ownWordsRevision, revision, "Swipe typing and the decoder rebuild")
        XCTAssertTrue(engine.neverOffered.contains("word"))
        let search = engine.suggestionSearch(token: "wo", before: "wo", predictionModel: nil)
        XCTAssertFalse(search.allows("word"))
        XCTAssertTrue(search.allows("work"))
        // The snapshot is a value: a later change doesn't reach a search already queued.
        CXHiddenSuggestions.restore("word")
        XCTAssertFalse(search.allows("word"))
        XCTAssertTrue(engine.suggestionSearch(token: "wo", before: "wo", predictionModel: nil).allows("word"))
    }

    func testReadsAreSafeFromAnyThread() {
        CXHiddenSuggestions.hide("word")
        XCTAssertEqual(Self.hammer(CXHiddenSuggestions.snapshot), 500)
        XCTAssertTrue(CXHiddenSuggestions.contains("w25"))
    }

    /// Reads and writes from many threads at once, off the main actor; returns how many
    /// iterations saw the hidden word both ways.
    nonisolated private static func hammer(_ snapshot: CXHiddenSuggestions.Snapshot) -> Int {
        let lock = NSLock()
        nonisolated(unsafe) var seen = 0
        DispatchQueue.concurrentPerform(iterations: 500) { i in
            if i.isMultiple(of: 25) { CXHiddenSuggestions.hide("w\(i)") }
            _ = CXCorrectionStrength.current
            guard CXHiddenSuggestions.contains("a word"), snapshot.contains("Word") else { return }
            lock.lock()
            seen += 1
            lock.unlock()
        }
        return seen
    }
}
