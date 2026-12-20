import Foundation

/// Phrase predictions (opt-in, off by default): short word sequences you type again and
/// again, offered whole in the strip ("see you " offers "tomorrow morning"; "see you to"
/// offers it in the typed word's place).
///
/// What it keeps is deliberately not a copy of what you write. It learns n-grams of at most
/// `maxOrder` words, all within one sentence and all typed on the keys (`CXPhraseTracker`).
/// An n-gram seen once is kept only as a salted 64-bit hash in a bounded ring (`seen`), so
/// one-off text never reaches disk as text; only a pattern seen a second time is stored as
/// words (`table`), with its count. Both are capped (`maxPatterns`, `maxSeen`), the least used
/// patterns going first. Nothing leaves the iPhone.
nonisolated struct CXPhraseModel: Codable, Equatable, Sendable {
    nonisolated struct Stat: Codable, Equatable, Sendable {
        /// The word as you last typed it mid-sentence (capitals kept).
        var display: String
        var count: Int
        /// `tick` when last seen, for eviction.
        var last: UInt32
    }

    static let currentVersion = 1
    /// Longest n-gram learned: up to three words of context and the word after them.
    static let maxOrder = 4
    static let maxContext = maxOrder - 1
    /// A pattern is offered once it was typed this many times.
    static let recurringCount = 2
    /// Patterns stored as words, at most.
    static let maxPatterns = 2000
    /// One-off n-gram hashes kept to notice a repeat, at most.
    static let maxSeen = 4096
    /// The start of a sentence, as a context word.
    static let sentenceStart = "^"
    static let maxWordLength = 24
    /// An extension word must be more than this share of what follows its context.
    static let extensionDominance = 0.5

    var version = Self.currentVersion
    /// "language|context words, lowercased" → next word, lowercased → its stat.
    private(set) var table: [String: [String: Stat]] = [:]
    /// Salted hashes of n-grams seen once, oldest first.
    private(set) var seen: [UInt64] = []
    let salt: UInt64
    private(set) var tick: UInt32 = 0
    /// When this model was last written (`CXPhraseStore`), against Delete what Hex learned.
    var savedAt: TimeInterval = 0
    private(set) var patternCount = 0
    private var seenSet: Set<UInt64> = []

    private enum CodingKeys: String, CodingKey {
        case version, table, seen, salt, tick, savedAt
    }

    init(salt: UInt64 = .random(in: 1...UInt64.max)) {
        self.salt = salt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        table = try container.decode([String: [String: Stat]].self, forKey: .table)
        seen = try container.decode([UInt64].self, forKey: .seen)
        salt = try container.decode(UInt64.self, forKey: .salt)
        tick = try container.decode(UInt32.self, forKey: .tick)
        savedAt = try container.decode(TimeInterval.self, forKey: .savedAt)
        seenSet = Set(seen)
        patternCount = table.values.reduce(0) { $0 + $1.count }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(table, forKey: .table)
        try container.encode(seen, forKey: .seen)
        try container.encode(salt, forKey: .salt)
        try container.encode(tick, forKey: .tick)
        try container.encode(savedAt, forKey: .savedAt)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.table == rhs.table && lhs.seen == rhs.seen && lhs.salt == rhs.salt && lhs.tick == rhs.tick
    }

    // MARK: - Learning

    /// Learns every n-gram (two words or more) that ends at `window`'s last word: a word that
    /// stood, with up to `maxContext` words before it in the same sentence (`sentenceStart`
    /// first when the sentence starts there).
    mutating func confirm(_ window: [String], language: String) {
        let window = Array(window.suffix(Self.maxOrder))
        guard window.count >= 2, let last = window.last, Self.isWord(last) else { return }
        let normalized = Self.normalizedDisplay(window)
        tick &+= 1
        for length in 2...normalized.count {
            observe(Array(normalized.suffix(length)), language: language)
        }
        if patternCount > Self.maxPatterns { prune() }
    }

    /// One n-gram: counted if stored, promoted from `seen` on its second sighting, else
    /// remembered by hash only.
    private mutating func observe(_ gram: [String], language: String) {
        guard let next = gram.last else { return }
        let key = Self.key(Array(gram.dropLast()), language: language)
        let nextKey = next.lowercased()
        let displaysAsTyped = gram.count < 2 || gram[gram.count - 2] != Self.sentenceStart
        if var stat = table[key]?[nextKey] {
            stat.count += 1
            stat.last = tick
            if displaysAsTyped { stat.display = next }
            table[key]?[nextKey] = stat
            return
        }
        let hash = Self.hash(key + "\u{1F}" + nextKey, salt: salt)
        if seenSet.remove(hash) != nil {
            seen.removeAll { $0 == hash }
            table[key, default: [:]][nextKey] = Stat(display: next, count: Self.recurringCount, last: tick)
            patternCount += 1
        } else {
            seen.append(hash)
            seenSet.insert(hash)
            if seen.count > Self.maxSeen {
                let drop = seen.count - Self.maxSeen
                for old in seen.prefix(drop) { seenSet.remove(old) }
                seen.removeFirst(drop)
            }
        }
    }

    /// Drops the least used, then least recent, patterns down to 90% of `maxPatterns`.
    private mutating func prune() {
        var all: [(key: String, next: String, stat: Stat)] = []
        for (key, nexts) in table { for (next, stat) in nexts { all.append((key, next, stat)) } }
        all.sort { ($0.stat.count, $0.stat.last) < ($1.stat.count, $1.stat.last) }
        let target = Self.maxPatterns * 9 / 10
        for item in all.prefix(max(0, all.count - target)) {
            table[item.key]?[item.next] = nil
            if table[item.key]?.isEmpty == true { table[item.key] = nil }
        }
        patternCount = table.values.reduce(0) { $0 + $1.count }
    }

    /// A word that starts a sentence was capitalized for that: kept lowercase unless it is
    /// "I" or one of its contractions, or typed in capitals.
    static func normalizedDisplay(_ window: [String]) -> [String] {
        guard let index = window.firstIndex(of: sentenceStart), index + 1 < window.count else { return window }
        var out = window
        let word = window[index + 1]
        let lower = word.lowercased()
        let rest = word.dropFirst()
        if word.first?.isUppercase == true, rest == rest.lowercased(), lower != "i", !lower.hasPrefix("i'") {
            out[index + 1] = lower
        }
        return out
    }

    // MARK: - Prediction

    /// The words most likely to follow `context` (oldest first, `sentenceStart` allowed),
    /// whose first starts with `prefix` when one is being typed: the longest context with a
    /// recurring pattern wins, then each further word is added only while it is recurring and
    /// follows at least `extensionDominance` of the time. Nil when nothing recurring follows,
    /// or when all it would offer is `prefix` itself.
    func predict(context: [String], prefix: String? = nil, language: String, maxWords: Int = 3) -> [String]? {
        let ctx = context.map { $0 == Self.sentenceStart ? $0 : $0.lowercased() }
        let lowerPrefix = prefix?.lowercased()
        guard maxWords >= 1, !ctx.isEmpty else { return nil }
        for length in stride(from: min(Self.maxContext, ctx.count), through: 1, by: -1) {
            let c = Array(ctx.suffix(length))
            guard let options = table[Self.key(c, language: language)] else { continue }
            let matching = options.filter { entry in lowerPrefix.map { entry.key.hasPrefix($0) } ?? true }
            guard let best = matching.max(by: { ($0.value.count, $0.value.last) < ($1.value.count, $1.value.last) }),
                  best.value.count >= Self.recurringCount else { continue }
            var words = [best.value.display]
            var path = c + [best.key]
            while words.count < maxWords, let next = dominantNext(after: path, language: language) {
                words.append(next.display)
                path.append(next.key)
            }
            if let lowerPrefix, words.count == 1, best.key == lowerPrefix { continue }
            return words
        }
        return nil
    }

    /// The word that dominates what follows the last two or three words of `path`.
    private func dominantNext(after path: [String], language: String) -> (key: String, display: String)? {
        for length in stride(from: min(Self.maxContext, path.count), through: 2, by: -1) {
            guard let options = table[Self.key(Array(path.suffix(length)), language: language)] else { continue }
            let total = options.values.reduce(0) { $0 + $1.count }
            guard let best = options.max(by: { ($0.value.count, $0.value.last) < ($1.value.count, $1.value.last) }),
                  best.value.count >= Self.recurringCount,
                  Double(best.value.count) > Self.extensionDominance * Double(total) else { return nil }
            return (best.key, best.value.display)
        }
        return nil
    }

    // MARK: - Text

    static func key(_ context: [String], language: String) -> String {
        language + "|" + context.map { $0 == sentenceStart ? $0 : $0.lowercased() }.joined(separator: " ")
    }

    static func hash(_ text: String, salt: UInt64) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 ^ salt
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character == "'"
    }

    /// Letters (and apostrophes inside), starting with a letter: no digits, marks, handles or
    /// paths, and no longer than `maxWordLength`.
    static func isWord(_ word: some StringProtocol) -> Bool {
        guard let first = word.first, first.isLetter, word.count <= maxWordLength else { return false }
        return word.allSatisfy(isWordCharacter)
    }

    /// Whether the text before a word puts it at the start of a sentence: nothing, a new line,
    /// or a sentence's closing mark and spaces.
    static func startsSentence(_ prefix: some StringProtocol) -> Bool {
        var rest = Substring(prefix)
        while rest.last == " " { rest = rest.dropLast() }
        guard let last = rest.last else { return true }
        return last.isNewline || last == "." || last == "!" || last == "?"
    }

    /// The words right before the cursor that a prediction reads (oldest first, at most
    /// `maxContext`, `sentenceStart` first where the sentence starts), and the word being typed.
    /// Only words joined by single spaces in the same sentence count; nil where the text before
    /// is not plain words (a comma, a handle, a path, two spaces).
    static func context(before text: String) -> (words: [String], token: String?)? {
        var rest = Substring(text.suffix(256))
        var token: String?
        if let last = rest.last, isWordCharacter(last) {
            let typed = String(rest.reversed().prefix(while: isWordCharacter).reversed())
            rest = rest.dropLast(typed.count)
            guard isWord(typed), rest.last.map({ $0 == " " || $0.isNewline }) ?? true else { return nil }
            token = typed
        }
        guard let end = rest.last else { return ([sentenceStart], token) }
        if end.isNewline { return ([sentenceStart], token) }
        guard end == " " else { return nil }
        rest = rest.dropLast()
        guard rest.last != " " else { return nil }
        var words: [String] = []
        while words.count < maxContext {
            guard let last = rest.last else {
                words.insert(sentenceStart, at: 0)
                break
            }
            guard isWordCharacter(last) else {
                if words.isEmpty { return startsSentence(rest) ? ([sentenceStart], token) : nil }
                if startsSentence(rest) { words.insert(sentenceStart, at: 0) }
                break
            }
            let word = String(rest.reversed().prefix(while: isWordCharacter).reversed())
            guard isWord(word) else { break }
            rest = rest.dropLast(word.count)
            if let glue = rest.last, glue != " ", !glue.isNewline { break }
            words.insert(word, at: 0)
            guard let separator = rest.last else {
                words.insert(sentenceStart, at: 0)
                break
            }
            if separator.isNewline {
                words.insert(sentenceStart, at: 0)
                break
            }
            rest = rest.dropLast()
            if let before = rest.last, !isWordCharacter(before) {
                if before != " ", startsSentence(rest) { words.insert(sentenceStart, at: 0) }
                break
            }
        }
        return words.contains(where: { $0 != sentenceStart }) || words == [sentenceStart] ? (words, token) : nil
    }
}

/// Which words the keys may teach `CXPhraseModel`: consecutive words of one sentence, each
/// started by a key (or a pick or swipe from the strip, never a paste, a dictation or text
/// already in the field), joined by single spaces. A word counts once it stood: the next word
/// was finished right after it, a closing mark or new line followed it, or the message was sent
/// with the next word typed (`finishSent`). A word changed in place (an autocorrection reverted,
/// a word retyped) replaces the last; anything else starts over.
nonisolated struct CXPhraseTracker: Equatable, Sendable {
    /// How much of the text before a word identifies where it starts and ends.
    static let anchorLength = 48
    static let localStartLimit = 12

    /// The sentence's words so far (`CXPhraseModel.sentenceStart` first where it starts),
    /// at most `CXPhraseModel.maxOrder`; the last one has not stood yet.
    private(set) var words: [String] = []
    /// The text before the cursor, `anchorLength` long, right after the last word.
    private(set) var tail: String?
    private var lastStart: String?
    private var localStarts: [String] = []
    private var lastContext: String?
    /// Words a pick just put in at once (a phrase), all finished by the same edit.
    var pendingWords = 0

    var isActive: Bool { !words.isEmpty || tail != nil || !localStarts.isEmpty || lastContext != nil }

    mutating func reset() {
        self = CXPhraseTracker()
    }

    /// A word was started by the keys after `before`, the text before the cursor.
    mutating func noteLocalStart(before: String) {
        let anchor = String(before.suffix(Self.anchorLength))
        if localStarts.last == anchor { return }
        localStarts.append(anchor)
        if localStarts.count > Self.localStartLimit { localStarts.removeFirst(localStarts.count - Self.localStartLimit) }
    }

    /// Reads the text before the cursor after one of the keys' edits; returns the windows
    /// (`CXPhraseModel.confirm`) of words that now stood.
    mutating func observe(_ context: String) -> [[String]] {
        lastContext = String(context.suffix(Self.anchorLength * 2))
        let pending = pendingWords
        pendingWords = 0
        let found = Self.completedWords(in: context, count: max(1, pending))
        guard let last = found.last else { return [] }
        var confirmed: [[String]] = []
        for item in found { process(prefix: item.prefix, word: item.word, into: &confirmed) }
        if !words.isEmpty, tail == Self.anchor(last.prefix, last.word), last.separators.contains(where: { $0 != " " }) {
            confirmed.append(window())
            words = []
        }
        return confirmed.filter { $0.count >= 2 }
    }

    /// The field emptied right after the keys' last edit (a message sent): the word being typed
    /// and the one before it stood. Starts over either way.
    mutating func finishSent() -> [[String]] {
        defer { reset() }
        guard !words.isEmpty, let tail, let context = lastContext,
              let lastCharacter = context.last, CXPhraseModel.isWordCharacter(lastCharacter) else { return [] }
        let token = String(context.reversed().prefix(while: CXPhraseModel.isWordCharacter).reversed())
        let prefix = context.dropLast(token.count)
        guard CXPhraseModel.isWord(token), prefix.hasSuffix(tail + " "),
              localStarts.contains(String(prefix.suffix(Self.anchorLength))) else { return [] }
        var out = [window()]
        words.append(token)
        trim()
        out.append(window())
        return out.filter { $0.count >= 2 }
    }

    private mutating func process(prefix: Substring, word: Substring, into confirmed: inout [[String]]) {
        let end = Self.anchor(prefix, word)
        if end == tail { return }
        let start = String(prefix.suffix(Self.anchorLength))
        guard CXPhraseModel.isWord(word), localStarts.contains(start) else {
            words = []
            tail = nil
            lastStart = nil
            return
        }
        if !words.isEmpty, let tail, prefix.hasSuffix(tail + " ") {
            confirmed.append(window())
            words.append(String(word))
        } else if !words.isEmpty, start == lastStart {
            words[words.count - 1] = String(word)
        } else {
            words = CXPhraseModel.startsSentence(prefix) ? [CXPhraseModel.sentenceStart, String(word)] : [String(word)]
        }
        lastStart = start
        tail = end
        trim()
    }

    private mutating func trim() {
        if words.count > CXPhraseModel.maxOrder { words.removeFirst(words.count - CXPhraseModel.maxOrder) }
    }

    private func window() -> [String] { Array(words.suffix(CXPhraseModel.maxOrder)) }

    private static func anchor(_ prefix: Substring, _ word: Substring) -> String {
        String((String(prefix.suffix(anchorLength)) + word).suffix(anchorLength))
    }

    /// The last `count` finished words before the cursor (each followed by a separator; the
    /// earlier ones by a single space), oldest first, with the text before each and the
    /// separators after the last. A word being typed at the cursor is skipped.
    static func completedWords(in context: String, count: Int) -> [(prefix: Substring, word: Substring, separators: Substring)] {
        var rest = Substring(context.suffix(256))
        while let last = rest.last, CXPhraseModel.isWordCharacter(last) { rest = rest.dropLast() }
        var separatorStart = rest.endIndex
        while separatorStart > rest.startIndex, !CXPhraseModel.isWordCharacter(rest[rest.index(before: separatorStart)]) {
            separatorStart = rest.index(before: separatorStart)
            if rest.distance(from: separatorStart, to: rest.endIndex) > 3 { return [] }
        }
        let separators = rest[separatorStart...]
        guard !separators.isEmpty else { return [] }
        rest = rest[..<separatorStart]
        var out: [(prefix: Substring, word: Substring, separators: Substring)] = []
        var trailing = separators
        while out.count < count {
            let length = rest.reversed().prefix(while: CXPhraseModel.isWordCharacter).count
            guard length > 0 else { break }
            let word = rest.suffix(length)
            let prefix = rest.dropLast(length)
            out.insert((prefix, word, trailing), at: 0)
            guard out.count < count, prefix.last == " " else { break }
            rest = prefix.dropLast()
            trailing = prefix.suffix(1)
        }
        return out
    }
}
