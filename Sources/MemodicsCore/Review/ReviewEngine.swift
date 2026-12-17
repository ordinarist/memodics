import Foundation

public enum ReviewEngineError: Error, Equatable {
    case noCurrentItem
    case vocabularyNotFound(Int64)
}

/// Ties the review pieces together for the review window: builds a session, supplies the
/// current card's content, records answers and offers "learn more". No UI, no network.
public final class ReviewEngine {

    public static let learnMoreCount = 10

    private let review: ReviewService
    private let vocabulary: VocabularyService
    private let newPerDay: Int
    public private(set) var session = ReviewSession(dueIds: [], newIds: [])

    public init(review: ReviewService, vocabulary: VocabularyService, newPerDay: Int) {
        self.review = review
        self.vocabulary = vocabulary
        self.newPerDay = newPerDay
    }

    /// Due cards first, then as many new words as today's allowance still permits.
    public func start() throws {
        let due = try review.dueCards().map(\.vocabularyId)
        let allowance = max(0, newPerDay - (try review.introducedToday()))
        let fresh = try review.newCandidates(limit: allowance).map(\.id)
        session = ReviewSession(dueIds: due, newIds: fresh)
    }

    /// Content for the session's current item; nil when the session is finished.
    public func currentCard() throws -> ReviewCardContent? {
        guard let item = session.current else { return nil }
        guard let word = try vocabulary.get(id: item.vocabularyId) else {
            throw ReviewEngineError.vocabularyNotFound(item.vocabularyId)
        }
        let card = try review.card(vocabularyId: item.vocabularyId)
        let reviewCount = card?.reviewCount ?? 0
        let seed = UInt64(bitPattern: item.vocabularyId) &* 0x9E3779B97F4A7C15 &+ UInt64(reviewCount)
        return ReviewCardBuilder.build(
            item: word, box: card?.box ?? 1, reviewCount: reviewCount,
            contexts: try review.contexts(for: word),
            distractorPool: try review.distractorPool(excluding: word.id),
            seed: seed)
    }

    /// Records the answer for the current item, then moves on.
    @discardableResult
    public func submit(result: ReviewResult, mode: ReviewMode, autoGraded: Bool,
                       responseMs: Int?) throws -> ReviewOutcome {
        guard let item = session.current else { throw ReviewEngineError.noCurrentItem }
        let outcome = try review.record(ReviewAnswer(
            vocabularyId: item.vocabularyId, mode: mode, result: result, autoGraded: autoGraded,
            isRelearn: item.isRelearn, responseMs: responseMs))
        session.advance(after: result)
        return outcome
    }

    /// Moves past the current item without recording anything (used when its card fails to load).
    public func skipCurrent() {
        session.skip()
    }

    public func canLearnMore() throws -> Bool {
        !(try review.newCandidates(limit: 1, excluding: session.queuedNewIds)).isEmpty
    }

    /// Queues up to `learnMoreCount` further new words; returns how many were added.
    @discardableResult
    public func learnMore() throws -> Int {
        let more = try review.newCandidates(limit: Self.learnMoreCount, excluding: session.queuedNewIds)
        session.appendNew(more.map(\.id))
        return more.count
    }

    public func nextDue() throws -> (dueAt: Date, count: Int)? {
        try review.nextDue()
    }
}
