@testable import HEX
import XCTest

final class CXProofreaderTests: XCTestCase {
    private func fixed(_ text: String) -> String { CXProofreader.check(text).corrected }
    private func kinds(_ text: String) -> [CXProofreadKind] { CXProofreader.check(text).issues.map(\.kind) }

    // MARK: Rules

    func testRepeatedWord() {
        XCTAssertEqual(fixed("I think the the meeting is tomorrow"), "I think the meeting is tomorrow")
        XCTAssertEqual(kinds("I think the the meeting is tomorrow"), [.repeatedWord])
    }

    func testLegitimateRepeatsAndNamesAreLeft() {
        for text in ["That that is, is. He had had enough.", "We met in Bora Bora.", "Okay, bye bye"] {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testArticleAgreement() {
        XCTAssertEqual(fixed("I saw a apple and an car."), "I saw an apple and a car.")
        XCTAssertEqual(fixed("It took a hour and a honest effort."), "It took an hour and an honest effort.")
        XCTAssertEqual(fixed("It is an user, an one-time thing and a umbrella."),
                       "It is a user, a one-time thing and an umbrella.")
    }

    func testArticleLeavesAmbiguousCases() {
        for text in ["Plan a or plan b.", "It was an X-ray and an FBI agent.", "He had an unimportant detail and a European trip.",
                     "It is an historic day."] {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testSubjectVerbAgreement() {
        XCTAssertEqual(fixed("He don't know if they was coming."), "He doesn't know if they were coming.")
        XCTAssertEqual(fixed("She are an engineer."), "She is an engineer.")
        XCTAssertEqual(kinds("She are an engineer."), [.agreement])
    }

    func testAgreementLeavesQuestionsSubjunctiveAndObjects() {
        for text in ["If she were here, I'd go.", "Did he have it?", "Thank you is enough.", "Does it have a lid?"] {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testCapitalization() {
        XCTAssertEqual(fixed("hi. i'm here and i will go"), "Hi. I'm here and I will go")
    }

    func testCapitalizationSkipsAbbreviations() {
        for text in ["Meet at 9 a.m. tomorrow.", "Mr. smith came.", "Use one, e.g. this one."] {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testPunctuationAndSpacing() {
        XCTAssertEqual(fixed("Hello ,world.Next time  ok"), "Hello, world. Next time ok")
        XCTAssertEqual(fixed("Wait.. what,, really"), "Wait. what, really")
    }

    func testEmoticonsAndEllipsisAreLeft() {
        for text in ["Ok :) see you ;)", "Well... maybe", "Really?!"] {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testCommonSlips() {
        XCTAssertEqual(fixed("You could of told me its a deal."), "You could have told me it's a deal.")
        XCTAssertEqual(fixed("This is better then alot of things. dont worry"),
                       "This is better than a lot of things. Don't worry")
        XCTAssertEqual(fixed("your welcome!"), "You're welcome!")
        XCTAssertEqual(fixed("It would of course help."), "It would of course help.")
    }

    func testKeepsCurlyApostrophes() {
        XCTAssertEqual(fixed("It’s fine, dont worry"), "It’s fine, don’t worry")
    }

    // MARK: Protected text

    func testLeavesCodeLinksNumbersAndNames() {
        let untouched = [
            "Check https://example.com/the the and run `the the` now.",
            "Call 555-123-4567 or email bob@example.com, ok?",
            "let x = a apple;",
            "    the the indented code",
            "```\nif a == b { the the }\n```",
            "iPhone and macOS. #tag @user_name v1.2.3 file.swift",
            "Use ~/the the/path and a NASA test.",
        ]
        for text in untouched {
            XCTAssertEqual(fixed(text), text, text)
        }
    }

    func testCodeLineDoesNotShieldTheProseAroundIt() {
        XCTAssertEqual(fixed("the the fix:\n    let x = 1;\ni think so"), "The fix:\n    let x = 1;\nI think so")
    }

    // MARK: Safety

    func testOriginalIsPreservedAndEmptyIsClean() {
        let text = "i think the the plan"
        let result = CXProofreader.check(text)
        XCTAssertEqual(result.original, text)
        XCTAssertFalse(result.isClean)
        XCTAssertTrue(CXProofreader.check("").isClean)
        XCTAssertTrue(CXProofreader.check("This is fine.").isClean)
    }

    func testApplySubsetLeavesSkippedFixes() {
        let text = "i think the the plan"
        let issues = CXProofreader.check(text).issues
        let onlyRepeat = issues.filter { $0.kind == .repeatedWord }
        XCTAssertEqual(CXProofreader.apply(onlyRepeat, to: text), "i think the plan")
        XCTAssertEqual(CXProofreader.apply([], to: text), text)
    }

    func testApplySkipsStaleFixes() {
        let issues = CXProofreader.check("i think the the plan").issues
        // The text changed after checking: no fix may land on the wrong characters.
        XCTAssertEqual(CXProofreader.apply(issues, to: "We think so"), "We think so")
        XCTAssertEqual(CXProofreader.apply(issues, to: "i"), "I")
    }

    func testIsDeterministicAndIdempotent() {
        let text = "he don't know. i saw a apple ,really"
        XCTAssertEqual(CXProofreader.check(text), CXProofreader.check(text))
        let once = fixed(text)
        XCTAssertEqual(fixed(once), once)
    }

    func testContextShowsRemovedWordsAndSpaces() {
        let text = "I saw a car , the the end"
        let issues = CXProofreader.check(text).issues
        let shown = issues.map { CXProofreader.context(of: $0, in: text) }
        XCTAssertTrue(shown.contains { $0.before == "car ," && $0.after == "car," }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.before == "the the" && $0.after == "the" }, "\(shown)")
    }
}
