import XCTest
@testable import MemodicsCore

final class ReviewEngineTests: XCTestCase {

    private let day: TimeInterval = 86_400

    private func makeEngine(_ f: ReviewFixture, newPerDay: Int = 10) -> ReviewEngine {
        ReviewEngine(review: f.review, vocabulary: f.vocabulary, newPerDay: newPerDay)
    }

    /// Choice cards need distractors; understood words feed the pool without becoming review candidates.
    private func addDistractors(_ f: ReviewFixture) throws {
        for (i, meaning) in ["other one", "other two", "other three"].enumerated() {
            let w = try f.addWord("filler\(i)", meaning: meaning)
            try f.vocabulary.markUnderstood(id: w.id)
        }
    }

    func testStartQueuesDueThenNewWithinDailyLimit() throws {
        let f = try ReviewFixture.make()
        let dueWord = try f.addWord("alpha", meaning: "a")
        _ = try f.review.record(ReviewAnswer(vocabularyId: dueWord.id, mode: .choice,
                                             result: .remembered, autoGraded: true))
        f.clock.advance(4 * day)   // box 2 card (3-day interval) is now due
        let low = try f.addWord("beta", meaning: "b", lookups: 1)
        let high = try f.addWord("gamma", meaning: "c", lookups: 5)
        let mid = try f.addWord("delta", meaning: "d", lookups: 3)

        let engine = makeEngine(f, newPerDay: 2)
        try engine.start()

        var s = engine.session
        var queue: [ReviewQueueItem] = []
        while let item = s.current { queue.append(item); s.advance(after: .remembered) }
        XCTAssertEqual(queue, [
            ReviewQueueItem(vocabularyId: dueWord.id, isNew: false, isRelearn: false),
            ReviewQueueItem(vocabularyId: high.id, isNew: true, isRelearn: false),
            ReviewQueueItem(vocabularyId: mid.id, isNew: true, isRelearn: false),
        ])
        XCTAssertFalse(engine.session.queuedNewIds.contains(low.id))
    }

    func testSessionBeforeStartIsEmpty() throws {
        let f = try ReviewFixture.make()
        let engine = makeEngine(f)
        XCTAssertTrue(engine.session.isFinished)
        XCTAssertNil(try engine.currentCard())
    }

    func testNewWordShowsChoiceCardAndFirstAnswerCreatesBox2Card() throws {
        let f = try ReviewFixture.make()
        try addDistractors(f)
        let word = try f.addWord("alpha", meaning: "a", sentence: "An alpha sentence here.")
        let engine = makeEngine(f)
        try engine.start()

        let content = try XCTUnwrap(try engine.currentCard())
        XCTAssertEqual(content.mode, .choice)
        XCTAssertEqual(content.vocabularyId, word.id)
        XCTAssertNil(try f.review.card(vocabularyId: word.id))

        let outcome = try engine.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: 1200)
        XCTAssertEqual(try f.review.card(vocabularyId: word.id)?.box, 2)
        XCTAssertEqual(outcome.card.box, 2)
        XCTAssertTrue(engine.session.isFinished)
        XCTAssertNil(try engine.currentCard())
        XCTAssertEqual(try f.db.queryScalarInt("SELECT response_ms FROM review_log"), 1200)
    }

    func testBox3CardIsTyping() throws {
        let f = try ReviewFixture.make()
        try addDistractors(f)
        let word = try f.addWord("alpha", meaning: "a", sentence: "An alpha sentence here.")

        let first = makeEngine(f)
        try first.start()
        try first.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: nil)   // box 2
        f.clock.advance(4 * day)

        let second = makeEngine(f)
        try second.start()
        XCTAssertEqual(try second.currentCard()?.mode, .choice)   // box 2 still choice
        try second.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: nil)  // box 3
        XCTAssertEqual(try f.review.card(vocabularyId: word.id)?.box, 3)
        f.clock.advance(8 * day)

        let third = makeEngine(f)
        try third.start()
        XCTAssertEqual(try third.currentCard()?.mode, .typing)
    }

    func testForgottenCardComesBackOnceAsRelearnWithoutRescheduling() throws {
        let f = try ReviewFixture.make()
        let word = try f.addWord("alpha", meaning: "a")
        let engine = makeEngine(f)
        try engine.start()

        try engine.submit(result: .forgot, mode: .choice, autoGraded: true, responseMs: nil)
        let afterForgot = try XCTUnwrap(try f.review.card(vocabularyId: word.id))
        XCTAssertEqual(afterForgot.box, 1)
        XCTAssertEqual(engine.session.current,
                       ReviewQueueItem(vocabularyId: word.id, isNew: false, isRelearn: true))

        f.clock.advance(60)
        try engine.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: nil)
        let afterRelearn = try XCTUnwrap(try f.review.card(vocabularyId: word.id))
        XCTAssertEqual(afterRelearn.box, 1)
        XCTAssertEqual(afterRelearn.dueAt, afterForgot.dueAt)
        XCTAssertEqual(afterRelearn.reviewCount, afterForgot.reviewCount)
        XCTAssertTrue(engine.session.isFinished)
        XCTAssertEqual(try f.db.queryScalarInt("SELECT COUNT(*) FROM review_log WHERE is_relearn = 1"), 1)
    }

    func testDailyLimitCountsCardsIntroducedEarlierToday() throws {
        let f = try ReviewFixture.make()
        try f.addWord("alpha", meaning: "a", lookups: 2)
        try f.addWord("beta", meaning: "b", lookups: 1)

        let first = makeEngine(f, newPerDay: 1)
        try first.start()
        try first.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: nil)

        let second = makeEngine(f, newPerDay: 1)
        try second.start()
        XCTAssertTrue(second.session.queuedNewIds.isEmpty)
        XCTAssertTrue(second.session.isFinished)
    }

    func testLearnMoreAppendsUnqueuedNewWords() throws {
        let f = try ReviewFixture.make()
        for i in 1...12 { try f.addWord("word\(i)", meaning: "m\(i)", lookups: i) }
        let engine = makeEngine(f, newPerDay: 10)
        try engine.start()
        XCTAssertEqual(engine.session.queuedNewIds.count, 10)
        XCTAssertTrue(try engine.canLearnMore())

        XCTAssertEqual(try engine.learnMore(), 2)
        XCTAssertEqual(engine.session.queuedNewIds.count, 12)
        XCTAssertFalse(try engine.canLearnMore())
        XCTAssertEqual(try engine.learnMore(), 0)
    }

    func testLearnMoreIsCappedAtLearnMoreCount() throws {
        let f = try ReviewFixture.make()
        for i in 1...25 { try f.addWord("word\(i)", meaning: "m\(i)", lookups: i) }
        let engine = makeEngine(f, newPerDay: 0)
        try engine.start()
        XCTAssertTrue(engine.session.queuedNewIds.isEmpty)
        XCTAssertEqual(try engine.learnMore(), ReviewEngine.learnMoreCount)
        XCTAssertEqual(ReviewEngine.learnMoreCount, 10)
        XCTAssertTrue(try engine.canLearnMore())
    }

    func testSkipCurrentMovesOnWithoutRecording() throws {
        let f = try ReviewFixture.make()
        let a = try f.addWord("alpha", meaning: "a")
        let b = try f.addWord("beta", meaning: "b")
        for w in [a, b] {
            _ = try f.review.record(ReviewAnswer(vocabularyId: w.id, mode: .choice,
                                                 result: .remembered, autoGraded: true))
        }
        f.clock.advance(4 * day)
        let engine = makeEngine(f)
        try engine.start()
        let firstId = try XCTUnwrap(engine.session.current?.vocabularyId)
        let secondId = firstId == a.id ? b.id : a.id
        let logBefore = try f.db.queryScalarInt("SELECT COUNT(*) FROM review_log")
        let cardBefore = try f.review.card(vocabularyId: firstId)

        engine.skipCurrent()

        XCTAssertEqual(engine.session.current?.vocabularyId, secondId)
        XCTAssertEqual(engine.session.answeredCount, 0)
        XCTAssertEqual(try f.db.queryScalarInt("SELECT COUNT(*) FROM review_log"), logBefore)
        XCTAssertEqual(try f.review.card(vocabularyId: firstId), cardBefore)
    }

    func testSubmitWithNoCurrentItemThrows() throws {
        let f = try ReviewFixture.make()
        let engine = makeEngine(f)
        XCTAssertThrowsError(try engine.submit(result: .remembered, mode: .choice, autoGraded: true,
                                               responseMs: nil)) {
            XCTAssertEqual($0 as? ReviewEngineError, .noCurrentItem)
        }
    }

    func testCurrentCardThrowsWhenVocabularyIsGone() throws {
        let f = try ReviewFixture.make()
        let word = try f.addWord("alpha", meaning: "a")
        let engine = makeEngine(f)
        try engine.start()
        try f.db.execute("PRAGMA foreign_keys = OFF;")
        try f.db.execute("DELETE FROM vocabulary WHERE id = \(word.id);")
        XCTAssertThrowsError(try engine.currentCard()) {
            XCTAssertEqual($0 as? ReviewEngineError, .vocabularyNotFound(word.id))
        }
    }

    func testNextDueForwardsToService() throws {
        let f = try ReviewFixture.make()
        let word = try f.addWord("alpha", meaning: "a")
        let engine = makeEngine(f)
        XCTAssertNil(try engine.nextDue())
        let outcome = try f.review.record(ReviewAnswer(vocabularyId: word.id, mode: .choice,
                                                       result: .remembered, autoGraded: true))
        let next = try XCTUnwrap(try engine.nextDue())
        XCTAssertEqual(next.dueAt, outcome.card.dueAt)
        XCTAssertEqual(next.count, 1)
    }
}
