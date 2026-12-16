import Foundation

/// A context sentence split around the term being reviewed. For typing cards
/// `focus` and every other occurrence of the term are `ReviewCardBuilder.blank`.
/// Cards whose term cannot be located in any context show no sentence at all.
public struct ReviewSentence: Equatable, Sendable {
    public var before: String
    public var focus: String
    public var after: String

    public init(before: String, focus: String, after: String) {
        self.before = before
        self.focus = focus
        self.after = after
    }
}

/// Everything the review window needs to show one card.
public struct ReviewCardContent: Equatable, Sendable {
    public var vocabularyId: Int64
    public var lemma: String
    public var type: VocabularyType
    /// The meaning shown/expected: the sentence's own meaning when known.
    public var meaning: String
    public var mode: ReviewMode
    public var sentence: ReviewSentence?
    public var sourceApplication: String?
    public var choices: [String]
    public var correctChoiceIndex: Int?
    public var hint: String?
    public var acceptedAnswers: [String]

    public init(vocabularyId: Int64, lemma: String, type: VocabularyType, meaning: String,
                mode: ReviewMode, sentence: ReviewSentence?, sourceApplication: String?,
                choices: [String], correctChoiceIndex: Int?, hint: String?, acceptedAnswers: [String]) {
        self.vocabularyId = vocabularyId
        self.lemma = lemma
        self.type = type
        self.meaning = meaning
        self.mode = mode
        self.sentence = sentence
        self.sourceApplication = sourceApplication
        self.choices = choices
        self.correctChoiceIndex = correctChoiceIndex
        self.hint = hint
        self.acceptedAnswers = acceptedAnswers
    }
}

/// Deterministic SplitMix64 generator so shuffles are reproducible in tests.
public struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Pure card construction: choice in boxes 1–2, typing in 3–5, self-grade when
/// a choice card cannot be formed. No I/O, no clock.
public enum ReviewCardBuilder {
    public static let blank = "______"
    public static let maxExcerptLength = 300
    private static let distractorCount = 3

    public static func build(item: VocabularyItem, box: Int, reviewCount: Int,
                             contexts: [ReviewContext], distractorPool: [VocabularyItem],
                             seed: UInt64) -> ReviewCardContent {
        let usable = contexts.filter { !($0.text ?? "").isEmpty }
        let context = usable.isEmpty ? nil : usable[max(0, reviewCount) % usable.count]
        let meaning = nonBlank(context?.contextualMeaning) ?? item.meaning
        let accepted = acceptedAnswers(item: item, context: context, contexts: contexts)

        var content = ReviewCardContent(
            vocabularyId: item.id, lemma: item.lemma, type: item.type, meaning: meaning,
            mode: box <= 2 ? .choice : .typing, sentence: nil,
            sourceApplication: context?.sourceApplication, choices: [],
            correctChoiceIndex: nil, hint: nil, acceptedAnswers: accepted)

        let located = context.flatMap { locate(item: item, context: $0) }

        if content.mode == .typing {
            content.sentence = located.map {
                ReviewSentence(before: blankingMatches(of: $0.focus, in: $0.before), focus: blank,
                               after: blankingMatches(of: $0.focus, in: $0.after))
            }
            content.hint = hint(meaning: meaning, answer: located?.focus ?? item.lemma)
            return content
        }

        let wrong = distractors(for: item, excludingMeanings: [meaning, item.meaning],
                                pool: distractorPool, count: distractorCount, seed: seed)
        guard wrong.count >= distractorCount else {
            content.mode = .selfGrade
            content.sentence = located
            return content
        }
        var generator = SeededGenerator(seed: seed)
        let options = (wrong + [meaning]).shuffled(using: &generator)
        content.choices = options
        content.correctChoiceIndex = options.firstIndex(of: meaning)
        content.sentence = located
        return content
    }

    /// The sentence around `term` (whole-word, case-insensitive), or nil when absent.
    public static func excerpt(of text: String, around term: String,
                               maxLength: Int = maxExcerptLength) -> ReviewSentence? {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let match = firstMatch(of: needle, in: text) else { return nil }

        var sentenceStart = match.lowerBound
        var sentenceEnd = match.upperBound
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { _, range, _, _ in
            guard range.lowerBound < match.upperBound, range.upperBound > match.lowerBound else { return }
            sentenceStart = min(sentenceStart, range.lowerBound)
            sentenceEnd = max(sentenceEnd, range.upperBound)
        }
        while sentenceStart < match.lowerBound, text[sentenceStart].isWhitespace {
            sentenceStart = text.index(after: sentenceStart)
        }
        while sentenceEnd > match.upperBound, text[text.index(before: sentenceEnd)].isWhitespace {
            sentenceEnd = text.index(before: sentenceEnd)
        }

        return window(before: String(text[sentenceStart..<match.lowerBound]),
                      focus: String(text[match]),
                      after: String(text[match.upperBound..<sentenceEnd]),
                      maxLength: maxLength)
    }

    /// "meaning · p… o…": the meaning plus each answer word's first letter.
    public static func hint(meaning: String, answer: String) -> String {
        let initials = answer.split(whereSeparator: { $0.isWhitespace })
            .map { "\($0.first!)…" }
            .joined(separator: " ")
        return "\(meaning) · \(initials)"
    }

    /// Up to `count` meanings from other items: same type first, then nearest
    /// CEFR level, then seeded order. Skips the same lemma, excluded meanings
    /// and meanings repeated among the picks (compared normalized).
    public static func distractors(for item: VocabularyItem, excludingMeanings: [String],
                                   pool: [VocabularyItem], count: Int, seed: UInt64) -> [String] {
        var seen = Set(excludingMeanings.map(normalizedMeaning))
        let lemma = VocabularyService.canonicalLemma(item.lemma)
        var generator = SeededGenerator(seed: seed)
        let ranked = pool
            .map { (candidate: $0, tieBreak: generator.next()) }
            .filter { $0.candidate.id != item.id
                && VocabularyService.canonicalLemma($0.candidate.lemma) != lemma }
            .sorted { lhs, rhs in
                let l = rankKey(lhs.candidate, for: item), r = rankKey(rhs.candidate, for: item)
                if l.0 != r.0 { return l.0 < r.0 }
                if l.1 != r.1 { return l.1 < r.1 }
                return lhs.tieBreak < rhs.tieBreak
            }

        var picked: [String] = []
        for entry in ranked where picked.count < count {
            let meaning = entry.candidate.meaning
            let key = normalizedMeaning(meaning)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            picked.append(meaning)
        }
        return picked
    }

    // MARK: Helpers

    private static func rankKey(_ candidate: VocabularyItem, for item: VocabularyItem) -> (Int, Int) {
        (candidate.type == item.type ? 0 : 1, cefrDistance(candidate.cefr, item.cefr))
    }

    private static func cefrDistance(_ a: CEFRLevel?, _ b: CEFRLevel?) -> Int {
        guard let a, let b,
              let i = CEFRLevel.allCases.firstIndex(of: a),
              let j = CEFRLevel.allCases.firstIndex(of: b) else { return 3 }
        return abs(i - j)
    }

    private static func normalizedMeaning(_ meaning: String) -> String {
        meaning.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func acceptedAnswers(item: VocabularyItem, context: ReviewContext?,
                                        contexts: [ReviewContext]) -> [String] {
        let all = [context?.surfaceForm, item.lemma].compactMap { $0 } + contexts.map(\.surfaceForm)
        var seen = Set<String>()
        return all
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Tries the recorded surface form, then the lemma.
    private static func locate(item: VocabularyItem, context: ReviewContext) -> ReviewSentence? {
        guard let text = context.text else { return nil }
        for term in [context.surfaceForm, item.lemma] {
            if let found = excerpt(of: text, around: term) { return found }
        }
        return nil
    }

    /// A missing or whitespace-only meaning counts as absent.
    private static func nonBlank(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Whole-word, case-insensitive matcher for `term`.
    private static func wholeWordRegex(_ term: String) -> NSRegularExpression? {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: term) + "(?![\\p{L}\\p{N}])"
        return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static func firstMatch(of term: String, in text: String) -> Range<String.Index>? {
        guard let regex = wholeWordRegex(term),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return Range(result.range, in: text)
    }

    /// `text` with every whole-word, case-insensitive occurrence of `term` replaced by `blank`,
    /// so a typing card never shows its own answer elsewhere in the excerpt.
    private static func blankingMatches(of term: String, in text: String) -> String {
        guard !term.isEmpty, let regex = wholeWordRegex(term) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: blank))
    }

    /// Centres a `maxLength` window on the focus, "…" where text was cut; spare
    /// room on the shorter side goes to the longer one.
    private static func window(before: String, focus: String, after: String, maxLength: Int) -> ReviewSentence {
        let budget = max(0, maxLength - focus.count)
        guard before.count + after.count > budget else {
            return ReviewSentence(before: before, focus: focus, after: after)
        }
        var beforeBudget = budget / 2
        var afterBudget = budget - beforeBudget
        if before.count < beforeBudget { afterBudget += beforeBudget - before.count; beforeBudget = before.count }
        if after.count < afterBudget { beforeBudget += afterBudget - after.count; afterBudget = after.count }
        let cutBefore = before.count > beforeBudget
        let cutAfter = after.count > afterBudget
        return ReviewSentence(
            before: (cutBefore ? "…" : "") + String(before.suffix(beforeBudget)),
            focus: focus,
            after: String(after.prefix(afterBudget)) + (cutAfter ? "…" : ""))
    }
}
