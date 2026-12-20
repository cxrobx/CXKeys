import UIKit
import XCTest
@testable import HEX

/// Phrase predictions (`CXPhraseModel`, `CXPhraseTracker`, `CXPhraseStore`,
/// `FullKeyboardEngine+Phrases`): learned only from words typed on the keys while the switch
/// and Learn how I type are both on, kept as text only once recurring, offered in the strip
/// without changing what space puts in.
@MainActor
final class CXPhraseTests: XCTestCase {
    var target: FixtureTextTarget!
    var engine: FullKeyboardEngine!
    var store: CXPhraseStore!
    var journal: TypingJournal!
    var suiteName: String!
    var defaults: UserDefaults!
    var journalDirectory: URL!
    var now: TimeInterval = 100

    override func setUp() async throws {
        suiteName = "CXPhraseTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        journalDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        let settings = TypingJournalSettings(defaults: defaults)
        settings.isEnabled = true
        journal = TypingJournal(directory: journalDirectory, settings: settings)
        store = CXPhraseStore(defaults: defaults)
        store.saveDelay = 3600
        CXPhrasePreferences(defaults: defaults).isEnabled = true
        (target, engine) = makeEngine()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: journalDirectory)
    }

    func makeEngine(
        text: String = "", phrases: CXPhraseStore? = nil, learns: Bool = true, journal own: TypingJournal? = nil
    ) -> (FixtureTextTarget, FullKeyboardEngine) {
        let field = FixtureTextTarget(text: text)
        field.autocapitalizationType = UITextAutocapitalizationType.none
        let keys = FullKeyboardEngine(
            suggestionExecution: .immediate,
            target: field,
            autocorrect: AutocorrectEngine(learnedWords: LearnedWordsStore(defaults: defaults))
        )
        keys.width = 393
        keys.clock = { [unowned self] in self.now }
        keys.phraseStore = phrases ?? store
        if learns { keys.journal = own ?? journal }
        keys.configureForField()
        return (field, keys)
    }

    func tap(_ kind: KeyKind, on keys: FullKeyboardEngine? = nil) {
        let keys = keys ?? engine!
        let key = keys.layout.key(kind)!
        let at = CGPoint(x: key.frame.midX, y: key.frame.midY)
        keys.touchBegan(id: 1, at: at)
        keys.touchEnded(id: 1, at: at)
        now += 0.5
    }

    /// Types `text` on the keys: letters, spaces, and "\n" on return.
    func type(_ text: String, on keys: FullKeyboardEngine? = nil) {
        for character in text {
            switch character {
            case " ": tap(.space, on: keys)
            case "\n": tap(.returnKey, on: keys)
            default: tap(.character(String(character)), on: keys)
            }
        }
    }

    var phrases: [String] { engine.suggestions.map(\.replacement).filter { $0.contains(" ") } }

    // MARK: - Model

    func testOneOffTextIsKeptOnlyAsHashesAndARepeatBecomesAPattern() throws {
        var model = CXPhraseModel(salt: 7)
        model.confirm(["my", "secret", "plan"], language: "en")
        XCTAssertEqual(model.patternCount, 0)
        let once = try XCTUnwrap(String(data: JSONEncoder().encode(model), encoding: .utf8))
        XCTAssertFalse(once.contains("secret"), "one-off text never reaches disk as text")
        XCTAssertFalse(once.contains("plan"))
        XCTAssertNil(model.predict(context: ["my", "secret"], language: "en"))

        model.confirm(["my", "secret", "plan"], language: "en")
        XCTAssertEqual(model.patternCount, 2)
        XCTAssertEqual(model.predict(context: ["my", "secret"], language: "en"), ["plan"])
        let decoded = try JSONDecoder().decode(CXPhraseModel.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(decoded, model)
        XCTAssertEqual(decoded.patternCount, 2)
    }

    func testPredictionsExtendOnlyWhileAWordDominatesAndKeepLanguagesApart() {
        var model = CXPhraseModel(salt: 1)
        for _ in 0..<3 {
            for window in [["see", "you"], ["see", "you", "tomorrow"], ["see", "you", "tomorrow", "morning"]] {
                model.confirm(window, language: "en")
            }
        }
        XCTAssertEqual(model.predict(context: ["see", "you"], language: "en"), ["tomorrow", "morning"])
        XCTAssertEqual(model.predict(context: ["see", "you"], prefix: "tom", language: "en"), ["tomorrow", "morning"])
        XCTAssertNil(model.predict(context: ["see", "you"], prefix: "x", language: "en"))
        XCTAssertNil(model.predict(context: ["see", "you"], language: "fr"), "each language learns its own")
        XCTAssertEqual(model.predict(context: ["see", "you"], language: "en", maxWords: 1), ["tomorrow"])

        // Two endings as common as each other: the phrase stops before them.
        for _ in 0..<3 { model.confirm(["you", "tomorrow", "night"], language: "en") }
        XCTAssertEqual(model.predict(context: ["you"], language: "en"), ["tomorrow"])
    }

    func testPatternsStayWithinTheirLimits() {
        func letters(_ number: Int) -> String {
            var number = number
            var text = ""
            repeat {
                text.append(Character(Unicode.Scalar(UInt8(97 + number % 26))))
                number /= 26
            } while number > 0
            return text
        }
        var model = CXPhraseModel(salt: 3)
        for index in 0..<(CXPhraseModel.maxPatterns + 200) {
            let word = "w" + letters(index)
            model.confirm(["alpha", word], language: "en")
            model.confirm(["alpha", word], language: "en")
        }
        XCTAssertLessThanOrEqual(model.patternCount, CXPhraseModel.maxPatterns)
        XCTAssertLessThanOrEqual(model.seen.count, CXPhraseModel.maxSeen)
    }

    func testContextReadsOnlyPlainWordsOfTheSentence() {
        XCTAssertEqual(CXPhraseModel.context(before: "")?.words, ["^"])
        XCTAssertEqual(CXPhraseModel.context(before: "Hi there. see you to")?.words, ["^", "see", "you"])
        XCTAssertEqual(CXPhraseModel.context(before: "Hi there. see you to")?.token, "to")
        XCTAssertEqual(CXPhraseModel.context(before: "ok, see you ")?.words, ["see", "you"])
        XCTAssertEqual(CXPhraseModel.context(before: "one two three four ")?.words, ["two", "three", "four"])
        XCTAssertNil(CXPhraseModel.context(before: "see you  "), "two spaces")
        XCTAssertNil(CXPhraseModel.context(before: "ok, "))
        XCTAssertNil(CXPhraseModel.context(before: "foo-bar "))
        XCTAssertNil(CXPhraseModel.context(before: "see @you "))
        XCTAssertNil(CXPhraseModel.context(before: "at 5 "))
    }

    // MARK: - Tracker

    func testTrackerTeachesOnlyKeyStartedWordsThatStood() {
        var tracker = CXPhraseTracker()
        var context = ""
        var learned: [[String]] = []
        func keys(_ text: String) {
            for character in text {
                if character.isLetter, context.last.map({ !CXPhraseModel.isWordCharacter($0) }) ?? true {
                    tracker.noteLocalStart(before: context)
                }
                context.append(character)
                learned += tracker.observe(context)
                learned += tracker.observe(context)
            }
        }
        keys("see you soon")
        XCTAssertEqual(learned, [["^", "see"]], "a word stands once the next is finished; each once")
        keys(". ")
        XCTAssertEqual(learned, [["^", "see"], ["^", "see", "you"], ["^", "see", "you", "soon"]])

        // Text the keys didn't type (a paste) teaches nothing and starts over.
        learned = []
        context += "pasted words here "
        learned += tracker.observe(context)
        keys("then typed more ")
        XCTAssertEqual(learned, [["then", "typed"]], "no pasted word in any window; one word alone is no phrase")
    }

    func testTrackerTreatsAnEmptiedFieldAsASentMessage() {
        var tracker = CXPhraseTracker()
        var context = ""
        for character in "on my way" {
            if character.isLetter, context.last.map({ !CXPhraseModel.isWordCharacter($0) }) ?? true {
                tracker.noteLocalStart(before: context)
            }
            context.append(character)
            _ = tracker.observe(context)
        }
        XCTAssertEqual(tracker.finishSent(), [["^", "on", "my"], ["^", "on", "my", "way"]])
        XCTAssertFalse(tracker.isActive)
    }

    // MARK: - Keys: before and after

    /// The same lines replayed: nothing is offered after the first, the phrase after the
    /// second, and a tap puts all its words in with one space.
    func testARecurringPhraseIsOfferedOnlyAfterItRecurs() throws {
        type("see you tomorrow morning\n")
        type("see you ")
        XCTAssertTrue(phrases.isEmpty, "once is not a pattern: \(engine.suggestions)")
        type("tomorrow morning\n")
        type("see you ")
        let phrase = try XCTUnwrap(engine.suggestions.first { $0.replacement == "tomorrow morning" })
        XCTAssertEqual(phrase.kind, .nextWord)
        XCTAssertEqual(engine.suggestions.firstIndex(of: phrase), 1, "between words, the centre")
        XCTAssertFalse(engine.suggestions.contains(where: \.willAutoReplace))

        engine.acceptSuggestion(phrase)
        XCTAssertTrue(target.text.hasSuffix("\nsee you tomorrow morning "), target.text)
        tap(.returnKey)
        XCTAssertGreaterThan(store.patternCount, 0)
    }

    func testAPhraseCompletesTheWordBeingTypedInTheRightSlot() throws {
        for _ in 0..<2 { type("see you tomorrow morning\n") }
        type("see you to")
        XCTAssertEqual(engine.suggestions.first?.kind, .keepLiteral, "what you typed keeps the left slot")
        let phrase = try XCTUnwrap(engine.suggestions.last)
        XCTAssertEqual(phrase.replacement, "tomorrow morning")
        XCTAssertEqual(phrase.kind, .secondary)
        engine.acceptSuggestion(phrase)
        XCTAssertTrue(target.text.hasSuffix("\nsee you tomorrow morning "), target.text)
        let corrections = journal.current.corrections
        XCTAssertFalse(corrections.contains { $0.final.contains(" ") }, "no spelling learned from a phrase: \(corrections)")
    }

    /// Phrases change only the strip: the same keys put in the same text, and the
    /// autocorrection space applies is the same, with or without them.
    func testPhrasesNeverChangeWhatSpacePutsIn() throws {
        let plainDirectory = journalDirectory.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plainDirectory, withIntermediateDirectories: true)
        let plainJournal = TypingJournal(directory: plainDirectory, settings: TypingJournalSettings(defaults: defaults))
        let (plainField, plain) = makeEngine(phrases: CXPhraseStore(defaults: nil), journal: plainJournal)
        type("see you tomorrow morning\nsee you tomorrow morning\nsee you teh", on: plain)
        type("see you tomorrow morning\nsee you tomorrow morning\nsee you teh")
        XCTAssertEqual(engine.suggestions.first(where: \.willAutoReplace), plain.suggestions.first(where: \.willAutoReplace))
        type(" ", on: plain)
        type(" ")
        XCTAssertEqual(target.text, plainField.text)
    }

    // MARK: - Off, privacy and isolation

    func testNothingIsLearnedOrOfferedWhileTheSwitchIsOff() {
        CXPhrasePreferences(defaults: defaults).isEnabled = false
        for _ in 0..<3 { type("see you tomorrow morning\n") }
        XCTAssertEqual(store.patternCount, 0)
        CXPhrasePreferences(defaults: defaults).isEnabled = true
        type("see you ")
        XCTAssertTrue(phrases.isEmpty)
    }

    func testNothingIsLearnedWithLearnHowITypeOff() {
        let (_, keys) = makeEngine(learns: false)
        for _ in 0..<3 { type("see you tomorrow morning\n", on: keys) }
        XCTAssertEqual(store.patternCount, 0)
    }

    func testHidingAPhraseAndRestoringItDoesNotChangeTheDocument() {
        let old = CXCorrectionStore.useDefaults(nil)
        defer { CXCorrectionStore.useDefaults(old) }
        for _ in 0..<2 { type("see you tomorrow morning\n") }
        type("see you ")
        let document = target.text
        XCTAssertTrue(phrases.contains("tomorrow morning"))
        CXHiddenSuggestions.hide("Tomorrow morning")
        engine.refreshSuggestions()
        XCTAssertFalse(phrases.contains("tomorrow morning"))
        CXHiddenSuggestions.restoreAll()
        engine.refreshSuggestions()
        XCTAssertTrue(phrases.contains("tomorrow morning"))
        CXHiddenSuggestions.hide("morning")
        engine.refreshSuggestions()
        XCTAssertFalse(phrases.contains("tomorrow morning"))
        XCTAssertEqual(target.text, document)
    }

    func testWebSearchDoesNotTrainThePhraseModel() {
        target.keyboardType = .webSearch
        engine.configureForField()
        for _ in 0..<3 { type("see you tomorrow morning\n") }
        XCTAssertEqual(store.patternCount, 0)
        store.flush()
        XCTAssertFalse(store.preferences.hasHistory)
    }

    func testSensitiveFieldsNeitherLearnNorOffer() {
        for _ in 0..<2 { type("see you tomorrow morning\n") }
        let learned = store.patternCount
        for type in [UITextContentType.emailAddress, .username, .URL] {
            target.textContentType = type
            engine.configureForField()
            self.type("see you tomorrow morning\nsee you ")
            XCTAssertTrue(phrases.isEmpty, "\(type)")
        }
        target.textContentType = nil
        target.isSecureTextEntry = true
        engine.configureForField()
        self.type("see you tomorrow morning\nsee you ")
        XCTAssertTrue(phrases.isEmpty)
        XCTAssertEqual(store.patternCount, learned, "nothing learned there")
    }

    func testTextAlreadyThereOrPastedIsNeverLearned() {
        let existing = String(repeating: "see you tomorrow morning\n", count: 4)
        let (field, keys) = makeEngine(text: existing)
        type("ok\n", on: keys)
        XCTAssertEqual(store.patternCount, 0, "the document is read, not learned")

        // A paste, then the keys go on: the pasted words are in no pattern.
        for _ in 0..<3 {
            field.insertText("see you tomorrow ")
            keys.forgetTextAroundKeys()
            type("morning\n", on: keys)
        }
        XCTAssertEqual(store.patternCount, 0)
    }

    func testClearingOrDeleteWhatHexLearnedDropsWhatAKeyboardHolds() {
        for _ in 0..<2 { type("see you tomorrow morning\n") }
        store.flush()
        XCTAssertGreaterThan(CXPhrasePreferences(defaults: defaults).count, 0)

        let other = CXPhraseStore(defaults: defaults)
        XCTAssertEqual(other.patternCount, store.patternCount, "another process reads what was saved")
        CXPhrasePreferences(defaults: defaults).clear()
        XCTAssertEqual(store.patternCount, 0, "an open keyboard drops it")
        XCTAssertEqual(CXPhrasePreferences(defaults: defaults).count, 0)

        for _ in 0..<2 { type("see you tomorrow morning\n") }
        store.flush()
        XCTAssertGreaterThan(store.patternCount, 0)
        TypingJournalSettings(defaults: defaults).erasedAt = Date().timeIntervalSince1970 + 60
        XCTAssertEqual(store.patternCount, 0, "Delete what Hex learned erases phrases too")
        XCTAssertEqual(CXPhrasePreferences(defaults: defaults).count, 0)
    }

    func testStoresInSeparateSuitesShareNothing() throws {
        for _ in 0..<2 { type("see you tomorrow morning\n") }
        store.flush()
        let elsewhere = try XCTUnwrap(UserDefaults(suiteName: suiteName + "-other"))
        defer { elsewhere.removePersistentDomain(forName: suiteName + "-other") }
        XCTAssertEqual(CXPhraseStore(defaults: elsewhere).patternCount, 0)
    }

    // MARK: - Spaces, capitals, fit and vocabulary

    func testASentMessageTeachesItsLastWords() {
        for _ in 0..<2 {
            type("on my way")
            while target.hasText { target.deleteBackward() }
            engine.textDidChange()
        }
        type("on my ")
        XCTAssertTrue(engine.suggestions.contains { $0.replacement == "way" }, "\(engine.suggestions)")
    }

    func testPhrasesTakeTheCapitalsShiftWouldPutIn() throws {
        for _ in 0..<2 { type("on my way\n") }
        target.autocapitalizationType = .sentences
        engine.configureForField()
        tap(.returnKey)
        XCTAssertTrue(engine.suggestions.contains { $0.replacement == "On my way" }, "\(engine.suggestions)")
        engine.autoCapitalizes = false
        XCTAssertTrue(engine.suggestions.contains { $0.replacement == "on my way" }, "\(engine.suggestions)")
    }

    func testALongPhraseIsCutToFitItsSlot() {
        for _ in 0..<2 { type("thanks for everything wonderful\n") }
        engine.width = 320
        type("thanks for ")
        let offered = engine.suggestions.map(\.replacement)
        XCTAssertTrue(offered.allSatisfy { $0.count <= engine.phraseCharacterBudget || !$0.contains(" ") }, "\(offered)")
        XCTAssertTrue(offered.contains { $0.hasPrefix("everything") }, "\(offered)")
    }

    func testVocabularyPhrasesCompleteWithoutLearning() throws {
        let (field, keys) = makeEngine(learns: false)
        keys.autocorrect.setVocabulary(["New York City"])
        type("we love new york ", on: keys)
        XCTAssertTrue(keys.suggestions.contains { $0.replacement == "City" }, "\(keys.suggestions)")
        type("c", on: keys)
        let city = try XCTUnwrap(keys.suggestions.first { $0.replacement == "City" })
        keys.acceptSuggestion(city)
        XCTAssertTrue(field.text.lowercased().hasSuffix("new york city "), field.text)
        XCTAssertTrue(field.text.hasSuffix(" City "), field.text)

        let (_, other) = makeEngine(learns: false)
        other.autocorrect.setVocabulary(["New York City"])
        type("we love new y", on: other)
        XCTAssertTrue(other.suggestions.contains { $0.replacement == "York City" }, "\(other.suggestions)")
        XCTAssertEqual(store.patternCount, 0)

        CXPhrasePreferences(defaults: defaults).isEnabled = false
        let (_, off) = makeEngine(learns: false)
        off.autocorrect.setVocabulary(["New York City"])
        type("we love new york ", on: off)
        XCTAssertFalse(off.suggestions.contains { $0.replacement == "City" }, "off, as before")
    }
}
