import Foundation

public enum AnswerVerdict: Equatable, Sendable {
    case correct
    case almost(expected: String)
    case wrong(expected: String)

    /// The review window pre-selects this result; the user can still override it.
    public var suggestedResult: ReviewResult {
        switch self {
        case .correct, .almost: return .remembered
        case .wrong: return .forgot
        }
    }
}

/// Pure typed-answer checker for typing-mode review. Tolerates one typo on answers
/// long enough that a single edit is clearly a slip rather than a different word.
public enum AnswerChecker {
    /// Answers shorter than this must match exactly (a one-letter slip in "run" is not a typo).
    static let minLengthForTypoTolerance = 5
    static let maxTypoDistance = 1
    private static let trailingPunctuation: Set<Character> = [".", ",", "!", "?", ";", ":"]

    /// NFC-compose, trim, lowercase, collapse whitespace, fold smart quotes, strip trailing punctuation.
    public static func normalize(_ s: String) -> String {
        var text = s.precomposedStringWithCanonicalMapping
            .lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let last = text.last, trailingPunctuation.contains(last) {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    public static func check(_ input: String, accepted: [String]) -> AnswerVerdict {
        let fallback = accepted.first ?? ""
        let typed = normalize(input)
        guard !typed.isEmpty else { return .wrong(expected: fallback) }

        let normalizedAccepted = accepted.map { ($0, normalize($0)) }
        if normalizedAccepted.contains(where: { $0.1 == typed }) {
            return .correct
        }
        if let near = normalizedAccepted.first(where: {
            $0.1.count >= minLengthForTypoTolerance && editDistance(typed, $0.1) <= maxTypoDistance
        }) {
            return .almost(expected: near.0)
        }
        return .wrong(expected: fallback)
    }

    /// Levenshtein distance over user-perceived characters.
    public static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a)
        let y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }

        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                let substitution = previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }
}
