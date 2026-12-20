import Foundation

/// Offline English proofreading for the keyboard's writing tools: a small, deterministic,
/// rule-based checker. No network, no model, no logging. It only proposes fixes (each with a
/// plain-language reason); nothing is applied until the user taps Apply, and `apply` refuses
/// any fix whose original text no longer matches.
///
/// It flags only high-confidence slips (repeated words, a/an, pronoun–verb agreement,
/// capitalisation, punctuation spacing, a short list of common errors) and leaves alone
/// anything that looks like code, a link, an email, a handle, a number, an acronym or a
/// mixed-case name.
nonisolated enum CXProofreadKind: String, Sendable, Equatable {
    case repeatedWord, article, agreement, capitalization, punctuation, spacing, grammar
}

nonisolated struct CXProofreadIssue: Identifiable, Hashable, Sendable {
    /// Position in the result's issue list (stable for one check).
    let id: Int
    let kind: CXProofreadKind
    /// UTF-16 range in the original text.
    let range: NSRange
    let original: String
    let replacement: String
    let explanation: String
}

nonisolated struct CXProofreadResult: Equatable, Sendable {
    let original: String
    let issues: [CXProofreadIssue]

    /// The text with every issue fixed.
    var corrected: String { CXProofreader.apply(issues, to: original) }
    var isClean: Bool { issues.isEmpty }
}

nonisolated enum CXProofreader {
    static func check(_ text: String) -> CXProofreadResult {
        let ns = text as NSString
        guard ns.length > 0 else { return CXProofreadResult(original: text, issues: []) }
        var ctx = Context(text: text, ns: ns, protected: protectedRanges(in: text))
        ctx.repeatedWords()
        ctx.commonSlips()
        ctx.contractions()
        ctx.agreement()
        ctx.articles()
        ctx.standaloneI()
        ctx.sentenceCapitals()
        ctx.punctuation()
        ctx.spacing()
        let sorted = ctx.edits.sorted { $0.range.location < $1.range.location }
        let issues = sorted.enumerated().map { index, edit in
            CXProofreadIssue(id: index, kind: edit.kind, range: edit.range,
                             original: ns.substring(with: edit.range),
                             replacement: edit.replacement, explanation: edit.explanation)
        }
        return CXProofreadResult(original: text, issues: issues)
    }

    /// Applies the given fixes to `text`. A fix that is out of bounds, overlaps another, or
    /// whose original text no longer matches is skipped, so stale fixes can't corrupt text.
    static func apply(_ issues: [CXProofreadIssue], to text: String) -> String {
        let result = NSMutableString(string: text)
        var lowerBound = Int.max
        for issue in issues.sorted(by: { $0.range.location > $1.range.location }) {
            let r = issue.range
            guard r.location >= 0, NSMaxRange(r) <= result.length, NSMaxRange(r) <= lowerBound,
                  result.substring(with: r) == issue.original else { continue }
            result.replaceCharacters(in: r, with: issue.replacement)
            lowerBound = r.location
        }
        return result as String
    }

    /// The issue shown in context: the whole words around it, before and after the fix, so a
    /// removed space or word is visible ("the the" → "the", "car ," → "car,").
    static func context(of issue: CXProofreadIssue, in text: String) -> (before: String, after: String) {
        let ns = text as NSString
        guard issue.range.location >= 0, NSMaxRange(issue.range) <= ns.length else {
            return (issue.original, issue.replacement)
        }
        func isSpace(_ i: Int) -> Bool {
            guard let scalar = UnicodeScalar(ns.character(at: i)) else { return false }
            return CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        var start = issue.range.location, end = NSMaxRange(issue.range)
        // A fix at or inside whitespace also shows the word before it.
        if issue.original.trimmingCharacters(in: .whitespaces).isEmpty || (start < ns.length && isSpace(start)) {
            while start > 0, isSpace(start - 1) { start -= 1 }
        }
        while start > 0, !isSpace(start - 1) { start -= 1 }
        while end < ns.length, !isSpace(end) { end += 1 }
        // …and the word after, when the fix ends on whitespace.
        if end == NSMaxRange(issue.range), end > 0, isSpace(end - 1) || issue.original.isEmpty {
            while end < ns.length, isSpace(end) { end += 1 }
            while end < ns.length, !isSpace(end) { end += 1 }
        }
        let span = NSRange(location: start, length: end - start)
        let before = ns.substring(with: span)
        let local = NSRange(location: issue.range.location - start, length: issue.range.length)
        let after = (before as NSString).replacingCharacters(in: local, with: issue.replacement)
        return (before, after)
    }

    // MARK: - Protected spans

    /// Ranges no rule may touch: code (fenced, inline, code-looking lines), links, emails,
    /// phone numbers, handles, hashtags, and tokens with digits, underscores, slashes,
    /// internal capitals, all caps, or dotted parts (file names, versions, e.g.).
    static func protectedRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var ranges: [NSRange] = []
        let patterns = [
            "```[\\s\\S]*?(```|\\z)",                         // fenced code
            "`[^`\\n]*`",                                     // inline code
            "(?<!\\S)[@#][\\w.\\-]+",                         // handles, hashtags
            "\\S*[0-9_/\\\\<>{}\\[\\]=|~^$%&+*]\\S*",          // numbers, paths, symbols, markup
            "\\S*[a-z][A-Z]\\S*",                             // camelCase, iPhone, McDonald
            "\\b[A-Z]{2,}\\b",                                // acronyms, shouting
            "(?<![\\w.])(?:[A-Za-z0-9\\-]+\\.)+[A-Za-z0-9\\-]+\\.?", // dotted tokens
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: all) {
                // "end.Next" is a missing space between sentences, not a dotted token.
                if pattern.hasPrefix("(?<![\\w.])"),
                   ns.substring(with: match.range).range(of: "[a-z]{2}\\.[A-Z][a-z]", options: .regularExpression) != nil {
                    continue
                }
                ranges.append(match.range)
            }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue
                                              | NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            ranges += detector.matches(in: text, range: all).map(\.range)
        }
        // Code-looking lines are left whole.
        var location = 0
        for line in text.components(separatedBy: "\n") {
            let length = (line as NSString).length
            if looksLikeCode(line) { ranges.append(NSRange(location: location, length: length)) }
            location += length + 1
        }
        return ranges
    }

    static func looksLikeCode(_ line: String) -> Bool {
        if line.hasPrefix("    ") || line.hasPrefix("\t") || line.hasPrefix("$ ") { return true }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(";") || trimmed.hasSuffix("{") || trimmed == "}" { return true }
        for marker in ["=>", "==", "!=", "->", "::", "()", "</", "/>", "&&", "||", "+=", " = "] where line.contains(marker) {
            return true
        }
        return false
    }

    // MARK: - Rules

    struct Edit {
        let range: NSRange
        let replacement: String
        let kind: CXProofreadKind
        let explanation: String
    }

    struct Context {
        let text: String
        let ns: NSString
        let protected: [NSRange]
        var edits: [Edit] = []

        var all: NSRange { NSRange(location: 0, length: ns.length) }

        func isProtected(_ range: NSRange) -> Bool {
            protected.contains { NSIntersectionRange($0, range).length > 0 || (range.length == 0 && NSLocationInRange(range.location, $0)) }
        }

        /// Adds an edit unless it touches protected text or overlaps an earlier edit.
        mutating func add(_ range: NSRange, _ replacement: String, _ kind: CXProofreadKind, _ explanation: String,
                          guardRange: NSRange? = nil) {
            guard ns.substring(with: range) != replacement,
                  !isProtected(guardRange ?? range),
                  !edits.contains(where: { NSIntersectionRange($0.range, range).length > 0
                      || ($0.range.location == range.location) }) else { return }
            edits.append(Edit(range: range, replacement: replacement, kind: kind, explanation: explanation))
        }

        func matches(_ pattern: String, caseInsensitive: Bool = true) -> [NSTextCheckingResult] {
            let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
            return regex.matches(in: text, range: all)
        }

        func string(_ range: NSRange) -> String { range.location == NSNotFound ? "" : ns.substring(with: range) }

        /// The word before `location` (lowercased), or nil at a clause boundary (start of
        /// text, or after sentence or clause punctuation).
        func previousWord(before location: Int) -> String? {
            var i = location - 1
            while i >= 0, let scalar = UnicodeScalar(ns.character(at: i)), CharacterSet.whitespaces.contains(scalar) { i -= 1 }
            guard i >= 0 else { return nil }
            let end = i + 1
            var start = end
            while start > 0, let scalar = UnicodeScalar(ns.character(at: start - 1)),
                  CharacterSet.letters.contains(scalar) || scalar == "'" || scalar == "\u{2019}" { start -= 1 }
            // Punctuation or a line break: a boundary.
            if start == end { return nil }
            return ns.substring(with: NSRange(location: start, length: end - start)).lowercased()
        }

        // 1. "the the"
        mutating func repeatedWords() {
            let allowed: Set<String> = ["had", "that", "is", "do", "bye", "ha", "haha", "no", "so", "very", "really",
                                         "yeah", "well", "now", "ok", "okay", "hey", "knock", "tsk", "blah", "chop",
                                         "go", "yes", "far", "more", "again", "over", "many", "much", "hip", "boo",
                                         "night", "there", "come", "wait", "run", "please", "hello", "hi", "oh", "ho",
                                         "ya", "yay", "aye", "woo", "na", "la", "ta", "tut", "pom", "can", "who", "what"]
            for m in matches("\\b([\\p{L}']+)([ \\t]+)(\\1)\\b") {
                let first = string(m.range(at: 1)), second = string(m.range(at: 3))
                // "Bora Bora": a capitalised repeat is a name, not a slip.
                guard !allowed.contains(first.lowercased()), second.first?.isUppercase != true else { continue }
                let removal = NSRange(location: m.range(at: 1).location + m.range(at: 1).length,
                                      length: m.range(at: 2).length + m.range(at: 3).length)
                add(removal, "", .repeatedWord, "\u{201C}\(second)\u{201D} is repeated.", guardRange: m.range)
            }
        }

        // 2. could of, alot, your welcome, its a, better then
        mutating func commonSlips() {
            for m in matches("\\b(could|should|would|must|might)([ \\t]+)of\\b(?![ \\t]+course)") {
                let ofRange = NSRange(location: NSMaxRange(m.range(at: 2)), length: 2)
                add(ofRange, matchCase("have", string(ofRange)), .grammar,
                    "After \u{201C}\(string(m.range(at: 1)).lowercased())\u{201D}, write \u{201C}have\u{201D}, not \u{201C}of\u{201D}.")
            }
            for m in matches("\\balot\\b") {
                add(m.range, matchCase("a lot", string(m.range)), .grammar, "\u{201C}A lot\u{201D} is two words.")
            }
            for m in matches("\\bnoone\\b") {
                add(m.range, matchCase("no one", string(m.range)), .grammar, "\u{201C}No one\u{201D} is two words.")
            }
            for m in matches("\\b(your)[ \\t]+welcome(?=\\s*(?:[.!,)]|$))") {
                let r = m.range(at: 1)
                add(r, matchCase("you\u{2019}re", string(r)).replacingOccurrences(of: "\u{2019}", with: apostrophe(near: r)),
                    .grammar, "\u{201C}You\u{2019}re welcome\u{201D} means \u{201C}you are welcome\u{201D}.")
            }
            for m in matches("\\b(its)[ \\t]+(?:a|an|the|not|been|gonna)\\b") {
                let r = m.range(at: 1)
                add(r, matchCase("it" + apostrophe(near: r) + "s", string(r)), .grammar,
                    "\u{201C}It\u{2019}s\u{201D} (it is) needs an apostrophe; \u{201C}its\u{201D} is possessive.")
            }
            for m in matches("\\b(?:more|less|better|worse|rather|fewer|other)[ \\t]+(then)\\b") {
                let r = m.range(at: 1)
                add(r, matchCase("than", string(r)), .grammar, "Comparisons use \u{201C}than\u{201D}, not \u{201C}then\u{201D}.")
            }
        }

        // 3. dont, im, ive, thats
        mutating func contractions() {
            let fixes: [String: String] = [
                "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't", "wasnt": "wasn't",
                "werent": "weren't", "arent": "aren't", "couldnt": "couldn't", "shouldnt": "shouldn't",
                "wouldnt": "wouldn't", "hasnt": "hasn't", "havent": "haven't", "hadnt": "hadn't",
                "youre": "you're", "theyre": "they're", "thats": "that's", "whats": "what's", "im": "I'm",
                "ive": "I've", "youve": "you've", "theyve": "they've", "shouldve": "should've",
                "couldve": "could've", "wouldve": "would've",
            ]
            for m in matches("\\b(?:" + fixes.keys.sorted().joined(separator: "|") + ")\\b") {
                let word = string(m.range)
                guard let fixed = fixes[word.lowercased()] else { continue }
                let mark = apostrophe(near: m.range)
                let replacement = (fixed.hasPrefix("I") ? fixed : matchCase(fixed, word)).replacingOccurrences(of: "'", with: mark)
                add(m.range, replacement, .grammar, "Add the apostrophe: \u{201C}\(replacement)\u{201D}.")
            }
        }

        // 4. he don't, they was, she are
        mutating func agreement() {
            let rules: [(subjects: [String], verb: String, fix: String)] = [
                (["he", "she", "it"], "don't", "doesn't"),
                (["he", "she", "it"], "dont", "doesn't"),
                (["he", "she"], "have", "has"),
                (["he", "she", "it"], "are", "is"),
                (["he", "she"], "were", "was"),
                (["i", "you", "we", "they"], "doesn't", "don't"),
                (["i", "you", "we", "they"], "has", "have"),
                (["you", "we", "they"], "was", "were"),
                (["you", "we", "they"], "is", "are"),
                (["i"], "is", "am"),
                (["i"], "are", "am"),
            ]
            // Words after which a pronoun is the subject of a new clause.
            let clauseOpeners: Set<String> = ["and", "but", "so", "or", "because", "since", "then", "when", "if",
                                              "while", "although", "though", "that", "what", "where", "why", "how",
                                              "think", "know", "said", "says", "guess", "hope", "mean", "maybe",
                                              "now", "well", "yeah", "yes", "no", "ok", "okay", "oh", "cause",
                                              "unless", "until", "once", "before", "after", "whether", "who"]
            for rule in rules {
                let verb = NSRegularExpression.escapedPattern(for: rule.verb).replacingOccurrences(of: "'", with: "['\u{2019}]")
                for m in matches("\\b(" + rule.subjects.joined(separator: "|") + ")[ \\t]+(" + verb + ")\\b") {
                    let subject = string(m.range(at: 1)).lowercased()
                    let verbRange = m.range(at: 2)
                    // "were" after he/she is fine in "if she were"; only fix a plain past.
                    if rule.verb == "were", let prev = previousWord(before: m.range(at: 1).location),
                       ["if", "as", "wish", "though", "whether"].contains(prev) { continue }
                    if let prev = previousWord(before: m.range(at: 1).location), !clauseOpeners.contains(prev) { continue }
                    let fix = rule.fix.replacingOccurrences(of: "'", with: apostrophe(near: verbRange))
                    add(verbRange, matchCase(fix, string(verbRange)), .agreement,
                        "\u{201C}\(subject == "i" ? "I" : subject)\u{201D} takes \u{201C}\(rule.fix)\u{201D}, not \u{201C}\(string(verbRange).lowercased())\u{201D}.")
                }
            }
        }

        // 5. a apple, an car
        mutating func articles() {
            let skipNext: Set<String> = ["and", "or", "nor", "is", "as", "at", "in", "if", "of", "off", "on", "it",
                                         "its", "are", "am", "also", "else", "etc", "a", "an", "the", "i", "to",
                                         "be", "by", "up", "us", "was", "were", "for", "from", "with", "so"]
            let silentH = ["hour", "honest", "honor", "honour", "heir"]
            let consonantSound = ["one", "once", "uni", "use", "usu", "uti", "ure", "eu", "ewe", "unanim", "ukulele", "uk", "ufo", "uber", "uganda", "ubiq"]
            let vowelSoundUnPrefixes = ["unin", "unim", "unid", "unif"] // uninteresting, unimportant… start "un-" (vowel)
            for m in matches("\\b(an?)([ \\t]+)([\\p{L}][\\p{L}'\u{2019}-]*)") {
                let articleRange = m.range(at: 1), wordRange = m.range(at: 3)
                let article = string(articleRange), word = string(wordRange)
                let lower = word.lowercased()
                guard word.count >= 2, !skipNext.contains(lower) else { continue }
                // A capitalised article mid-sentence or a name after it: leave it.
                if word.first?.isUppercase == true, word.dropFirst().contains(where: \.isUppercase) { continue }
                // Letter names ("an X-ray", "an F-16") are read as letters: leave them.
                if word.first?.isUppercase == true, let second = word.dropFirst().first, !second.isLowercase { continue }
                let startsVowelLetter = "aeiou".contains(lower.first!)
                let vowelSound: Bool?
                if silentH.contains(where: { lower.hasPrefix($0) }) {
                    vowelSound = true
                } else if lower.hasPrefix("h") {
                    vowelSound = article.lowercased() == "a" ? false : nil // "an historic": leave it
                } else if consonantSound.contains(where: { lower.hasPrefix($0) })
                            && !vowelSoundUnPrefixes.contains(where: { lower.hasPrefix($0) }) {
                    vowelSound = false
                } else if lower.hasPrefix("u") {
                    vowelSound = (lower.hasPrefix("un") || lower.hasPrefix("um") || lower.hasPrefix("up")
                                  || lower.hasPrefix("ug") || lower.hasPrefix("ult") || lower.hasPrefix("us")) ? true : nil
                } else if lower.hasPrefix("oui") {
                    vowelSound = false
                } else {
                    vowelSound = startsVowelLetter
                }
                guard let vowelSound else { continue }
                let wanted = vowelSound ? "an" : "a"
                guard article.lowercased() != wanted else { continue }
                add(articleRange, matchCase(wanted, article), .article,
                    vowelSound ? "Use \u{201C}an\u{201D} before a vowel sound (\u{201C}an \(lower)\u{201D})."
                               : "Use \u{201C}a\u{201D} before a consonant sound (\u{201C}a \(lower)\u{201D}).",
                    guardRange: NSUnionRange(articleRange, wordRange))
            }
        }

        // 6. i → I
        mutating func standaloneI() {
            for m in matches("(?<![\\p{L}'\u{2019}.\\-])i(?=(?:['\u{2019}](?:m|ll|ve|d))?\\b)(?![.\\-])", caseInsensitive: false) {
                let after = NSMaxRange(m.range)
                let rest = ns.substring(from: after)
                if rest.hasPrefix(" in ") || rest.hasPrefix(" =") || rest.hasPrefix("++") || rest.hasPrefix(")") { continue }
                add(m.range, "I", .capitalization, "The pronoun \u{201C}I\u{201D} is always capitalised.")
            }
        }

        // 7. capital at the start of the text and after . ! ?
        mutating func sentenceCapitals() {
            let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "approx", "no", "jr",
                                              "sr", "inc", "ltd", "co", "prof", "fig", "e.g", "i.e", "cf", "al"]
            for m in matches("(?:\\A|(?<=[^.][.!?])[ \\t]+)([a-z])", caseInsensitive: false) {
                let letter = m.range(at: 1)
                if letter.location > 0 {
                    // Find the word before the punctuation.
                    let before = ns.substring(to: m.range.location)
                    let lastToken = before.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).last.map(String.init) ?? ""
                    let bare = lastToken.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!?\"')\u{201D}\u{2019}"))
                    // "Mr.", "a.m.", "U.S.", a lone initial: an abbreviation, not a sentence end.
                    if lastToken.hasSuffix("."), abbreviations.contains(bare) || bare.count == 1 || bare.contains(".") { continue }
                }
                // Leave a lowercase word that is protected (a handle, a link, code).
                let wordEnd = ns.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines,
                                                  range: NSRange(location: letter.location, length: ns.length - letter.location))
                let word = NSRange(location: letter.location,
                                   length: (wordEnd.location == NSNotFound ? ns.length : wordEnd.location) - letter.location)
                // A fix already starts here ("your welcome", "dont"): capitalise it instead.
                if let i = edits.firstIndex(where: { $0.range.location == letter.location }) {
                    let e = edits[i]
                    if let first = e.replacement.first, first.isLowercase {
                        edits[i] = Edit(range: e.range, replacement: e.replacement.prefix(1).uppercased() + e.replacement.dropFirst(),
                                        kind: e.kind, explanation: e.explanation + " Start the sentence with a capital letter.")
                    }
                    continue
                }
                add(letter, string(letter).uppercased(), .capitalization,
                    letter.location == 0 ? "Start with a capital letter." : "Start the sentence with a capital letter.",
                    guardRange: word)
            }
        }

        // 8. hello ,world / hello,world / end.Next / ,,
        mutating func punctuation() {
            // "hello ,world": the comma belongs to the word before it.
            for m in matches("(?<=\\p{L})[ \\t]+([,;])(?=\\p{Ll})") {
                let mark = string(m.range(at: 1))
                add(m.range, mark + " ", .punctuation, "Put \u{201C}\(mark)\u{201D} straight after the word, then a space.",
                    guardRange: NSRange(location: m.range.location - 1, length: m.range.length + 2))
            }
            for m in matches("[ \\t]+(?=[,.!?;:](?:\\s|$))") {
                guard m.range.location > 0 else { continue }
                let prev = ns.character(at: m.range.location - 1)
                guard let scalar = UnicodeScalar(prev), CharacterSet.letters.contains(scalar) else { continue }
                let mark = string(NSRange(location: NSMaxRange(m.range), length: 1))
                add(m.range, "", .punctuation, "No space before \u{201C}\(mark)\u{201D}.",
                    guardRange: NSRange(location: m.range.location - 1, length: m.range.length + 2))
            }
            for m in matches("(?<=[a-z]{2})([,;])(?=[a-z]{2})", caseInsensitive: false) {
                let mark = string(m.range)
                add(NSRange(location: NSMaxRange(m.range), length: 0), " ", .punctuation,
                    "Add a space after \u{201C}\(mark)\u{201D}.", guardRange: NSRange(location: m.range.location - 2, length: 5))
            }
            for m in matches("(?<=[a-z]{2})([.!?])(?=[A-Z][a-z])", caseInsensitive: false) {
                let mark = string(m.range)
                add(NSRange(location: NSMaxRange(m.range), length: 0), " ", .punctuation,
                    "Add a space after \u{201C}\(mark)\u{201D}.", guardRange: NSRange(location: m.range.location - 2, length: 4))
            }
            for m in matches("(?<=[\\p{L}]),{2,}(?!,)|(?<=[\\p{L}])\\.\\.(?!\\.)") {
                let mark = string(NSRange(location: m.range.location, length: 1))
                add(m.range, mark, .punctuation, "Doubled \u{201C}\(mark)\u{201D}.")
            }
        }

        // 9. extra spaces between words
        mutating func spacing() {
            for m in matches("(?<=\\S)[ ]{2,}(?=\\S)") {
                add(m.range, " ", .spacing, "Extra spaces between words.")
            }
        }

        // MARK: Helpers

        /// Matches the case pattern of `original`: ALL CAPS, Capitalised, or lowercase.
        func matchCase(_ replacement: String, _ original: String) -> String {
            let letters = original.filter(\.isLetter)
            if letters.count > 1, letters.allSatisfy(\.isUppercase) { return replacement.uppercased() }
            if original.first?.isUppercase == true { return replacement.prefix(1).uppercased() + replacement.dropFirst() }
            return replacement
        }

        /// The apostrophe style the user already types (curly if any curly one is in the text).
        func apostrophe(near _: NSRange) -> String {
            text.contains("\u{2019}") ? "\u{2019}" : "'"
        }
    }
}
