import Foundation
import NaturalLanguage

/// A word-level before/after comparison for rewrite previews. Pure and on-device: it never
/// leaves the keyboard and logs nothing.
nonisolated enum CXWritingDiff {
    enum Kind: Equatable, Sendable { case same, removed, added }

    struct Segment: Equatable, Sendable {
        let kind: Kind
        let text: String
    }

    /// Token cap per side: LCS is O(n·m), so very long passages skip the comparison.
    static let maxTokens = 700

    /// Words and the whitespace between them, kept as separate tokens so the output rejoins
    /// to the exact original and result.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var currentIsSpace: Bool?
        for character in text {
            let isSpace = character.isWhitespace
            if currentIsSpace != nil, currentIsSpace != isSpace {
                out.append(current)
                current = ""
            }
            current.append(character)
            currentIsSpace = isSpace
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Removed and added runs, merged so each kind appears as one run between unchanged text.
    /// Returns nil when either side is too long to compare.
    static func segments(from old: String, to new: String) -> [Segment]? {
        let a = tokens(old), b = tokens(new)
        guard a.count <= maxTokens, b.count <= maxTokens else { return nil }
        let n = a.count, m = b.count
        // Each entry is a subsequence length bounded by maxTokens.
        var table = Array(repeating: Array(repeating: UInt16(0), count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var raw: [Segment] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                raw.append(Segment(kind: .same, text: a[i])); i += 1; j += 1
            } else if i < n, j == m || table[i + 1][j] >= table[i][j + 1] {
                // Removals first, so the old words read before their replacements.
                raw.append(Segment(kind: .removed, text: a[i])); i += 1
            } else {
                raw.append(Segment(kind: .added, text: b[j])); j += 1
            }
        }
        var merged: [Segment] = []
        for segment in raw {
            if let last = merged.last, last.kind == segment.kind {
                merged[merged.count - 1] = Segment(kind: last.kind, text: last.text + segment.text)
            } else {
                merged.append(segment)
            }
        }
        return merged
    }

    /// How many words changed, for the summary and VoiceOver.
    static func changedWordCount(_ segments: [Segment]) -> Int {
        segments.filter { $0.kind != .same }
            .reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }
}

/// Which way a typed translation goes. `source == nil` means detect it from the text.
nonisolated struct CXTranslateDirection: Equatable, Sendable {
    var source: String?
    var target: String

    /// The reverse direction, or nil when the source isn't known or matches the target.
    func swapped(detected: String?) -> CXTranslateDirection? {
        guard let from = source ?? detected, !Self.sameLanguage(from, target) else { return nil }
        return CXTranslateDirection(source: target, target: from)
    }

    static func sameLanguage(_ a: String, _ b: String) -> Bool {
        let la = Locale.Language(identifier: a), lb = Locale.Language(identifier: b)
        guard let ca = la.languageCode, let cb = lb.languageCode else { return a == b }
        return ca == cb
    }

    /// The text's dominant language as a BCP 47 code, detected on the device.
    static func detect(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let language = NLLanguageRecognizer.dominantLanguage(for: trimmed),
              language != .undetermined else { return nil }
        return language.rawValue
    }
}
