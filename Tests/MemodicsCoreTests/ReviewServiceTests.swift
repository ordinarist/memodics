import XCTest
@testable import MemodicsCore

final class ReviewServiceTests: XCTestCase {

    private func insertCard(_ f: ReviewFixture, _ id: Int64, box: Int, dueAt: Date,
                            introducedAt: Date = Date(timeIntervalSince1970: 0), reviewCount: Int = 1) throws {
        try f.db.run("""
            INSERT INTO review_card (vocabulary_id, box, due_at, introduced_at, review_count, lapse_count)
            VALUES (?, ?, ?, ?, ?, 0)
            """, [.int(id), .int(Int64(box)), .double(dueAt.timeIntervalSince1970),
                  .double(introducedAt.timeIntervalSince1970), .int(Int64(reviewCount))])
    }

    @discardableResult
    private func answer(_ f: ReviewFixture, _ id: Int64, _ result: ReviewResult = .remembered,
                        relearn: Bool = false) throws -> ReviewOutcome {
        try f.review.record(ReviewAnswer(vocabularyId: id, mode: .choice, result: result,
                                         autoGraded: true, isRelearn: relearn))
    }

    func testFirstAnswerCreatesCardRememberedGoesToBox2() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        let out = try f.review.record(ReviewAnswer(vocabularyId: w.id, mode: .choice, result: .remembered, autoGraded: true))
        XCTAssertEqual(out.card.box, 2)
        XCTAssertEqual(out.card.dueAt, date(2026, 12, 18, 4))
        XCTAssertEqual(out.card.introducedAt, f.clock.current)
        XCTAssertEqual(out.card.reviewCount, 1)
        XCTAssertFalse(out.graduated)
        XCTAssertEqual(try f.review.card(vocabularyId: w.id), out.card)
    }

    func testFirstAnswerForgotStaysBox1DueTomorrow() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        let out = try answer(f, w.id, .forgot)
        XCTAssertEqual(out.card.box, 1)
        XCTAssertEqual(out.card.dueAt, date(2026, 12, 16, 4))
        XCTAssertEqual(out.card.lapseCount, 1)
        XCTAssertEqual(out.card.reviewCount, 1)
        XCTAssertEqual(out.card.lastReviewedAt, f.clock.current)
    }

    func testBox5RememberedGraduatesAndStaysBox5() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try insertCard(f, w.id, box: 5, dueAt: Date(timeIntervalSince1970: 0), reviewCount: 4)
        let out = try answer(f, w.id)
        XCTAssertEqual(out.card.box, 5)
        XCTAssertTrue(out.graduated)
        XCTAssertEqual(out.card.dueAt, date(2027, 1, 19, 4))
        XCTAssertEqual(out.card.reviewCount, 5)
    }

    func testRelearnAnswerIsLoggedButDoesNotChangeCard() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        let first = try answer(f, w.id, .forgot)
        f.clock.advance(60)
        let relearn = try answer(f, w.id, .remembered, relearn: true)
        XCTAssertEqual(relearn.card, first.card)
        XCTAssertFalse(relearn.graduated)
        XCTAssertEqual(try f.review.card(vocabularyId: w.id), first.card)

        let rows = try f.db.query("SELECT is_relearn, box_before, box_after FROM review_log ORDER BY id") {
            (relearn: $0.intValue(0), before: $0.intValue(1), after: $0.intValue(2))
        }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].relearn, 0)
        XCTAssertEqual(rows[1].relearn, 1)
        XCTAssertEqual(rows[1].before, rows[1].after)
    }

    func testLogRowCapturesModeResultAutoGradedBoxesAndResponseTime() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try f.review.record(ReviewAnswer(vocabularyId: w.id, mode: .choice, result: .remembered, autoGraded: true))
        f.clock.advance(3600)
        try f.review.record(ReviewAnswer(vocabularyId: w.id, mode: .typing, result: .forgot,
                                         autoGraded: false, responseMs: 1234))

        struct Log: Equatable {
            var vocabularyId: Int64; var reviewedAt: Double; var mode: String; var result: String
            var autoGraded: Int; var before: Int; var after: Int; var relearn: Int; var responseMs: String?
        }
        let logs = try f.db.query("""
            SELECT vocabulary_id, reviewed_at, mode, result, auto_graded, box_before, box_after, is_relearn,
                   CAST(response_ms AS TEXT)
            FROM review_log ORDER BY id
            """) {
            Log(vocabularyId: $0.int(0), reviewedAt: $0.double(1), mode: $0.string(2), result: $0.string(3),
                autoGraded: $0.intValue(4), before: $0.intValue(5), after: $0.intValue(6),
                relearn: $0.intValue(7), responseMs: $0.stringOptional(8))
        }
        XCTAssertEqual(logs, [
            Log(vocabularyId: w.id, reviewedAt: date(2026, 12, 15, 10).timeIntervalSince1970, mode: "choice",
                result: "remembered", autoGraded: 1, before: 1, after: 2, relearn: 0, responseMs: nil),
            Log(vocabularyId: w.id, reviewedAt: date(2026, 12, 15, 11).timeIntervalSince1970, mode: "typing",
                result: "forgot", autoGraded: 0, before: 2, after: 1, relearn: 0, responseMs: "1234"),
        ])
    }

    func testRecordNeverTouchesVocabularyColumns() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần", lookups: 3)
        f.clock.advance(86_400)
        func snapshot() throws -> [String] {
            try f.db.query("SELECT lookup_count, last_seen_at, status FROM vocabulary WHERE id = \(w.id)") {
                "\($0.intValue(0))|\($0.double(1))|\($0.string(2))"
            }
        }
        let before = try snapshot()
        try answer(f, w.id, .remembered)
        try answer(f, w.id, .forgot)
        XCTAssertEqual(try snapshot(), before)
    }

    func testDueCardsExcludeFutureAndUnderstoodAndAreOrdered() throws {
        let f = try ReviewFixture.make()
        let overdue = try f.addWord("overdue", meaning: "a")
        let today = try f.addWord("today", meaning: "b")
        let future = try f.addWord("future", meaning: "c")
        let understood = try f.addWord("understood", meaning: "d")
        try insertCard(f, today.id, box: 1, dueAt: date(2026, 12, 15, 4))
        try insertCard(f, overdue.id, box: 2, dueAt: date(2026, 12, 14, 4))
        try insertCard(f, future.id, box: 1, dueAt: date(2026, 12, 18, 4))
        try insertCard(f, understood.id, box: 1, dueAt: date(2026, 12, 13, 4))
        try f.vocabulary.markUnderstood(id: understood.id)

        XCTAssertEqual(try f.review.dueCards().map(\.vocabularyId), [overdue.id, today.id])
    }

    func testNewCandidatesOrderedByLookupsExcludingCardsUnderstoodAndExcluded() throws {
        let f = try ReviewFixture.make()
        let one = try f.addWord("one", meaning: "a", lookups: 1)
        let five = try f.addWord("five", meaning: "b", lookups: 5)
        let three = try f.addWord("three", meaning: "c", lookups: 3)
        let carded = try f.addWord("carded", meaning: "d", lookups: 9)
        let understood = try f.addWord("understood", meaning: "e", lookups: 8)
        try insertCard(f, carded.id, box: 1, dueAt: date(2026, 12, 16, 4))
        try f.vocabulary.markUnderstood(id: understood.id)

        XCTAssertEqual(try f.review.newCandidates(limit: 10, excluding: [five.id]).map(\.id), [three.id, one.id])
        XCTAssertEqual(try f.review.newCandidates(limit: 2).map(\.id), [five.id, three.id])
    }

    func testCountsCapNewByDailyLimitMinusIntroducedToday() throws {
        let f = try ReviewFixture.make()
        var ids: [Int64] = []
        for i in 0..<12 { ids.append(try f.addWord("word\(i)", meaning: "m\(i)").id) }
        for id in ids.prefix(3) { try answer(f, id) }
        XCTAssertEqual(try f.review.introducedToday(), 3)
        XCTAssertEqual(try f.review.counts(newPerDay: 10), ReviewCounts(due: 0, newAvailable: 7))
        // Limit already reached: never negative.
        XCTAssertEqual(try f.review.counts(newPerDay: 2), ReviewCounts(due: 0, newAvailable: 0))
        // Fewer eligible words than the allowance.
        XCTAssertEqual(try f.review.counts(newPerDay: 50), ReviewCounts(due: 0, newAvailable: 9))
    }

    func testCountsIncludeDueCardsSeparately() throws {
        let f = try ReviewFixture.make()
        let a = try f.addWord("a", meaning: "x")
        try f.addWord("b", meaning: "y")
        try insertCard(f, a.id, box: 1, dueAt: date(2026, 12, 15, 4))
        XCTAssertEqual(try f.review.counts(newPerDay: 10), ReviewCounts(due: 1, newAvailable: 1))
    }

    func testIntroducedTodayUsesRollover() throws {
        let f = try ReviewFixture.make(at: date(2026, 12, 16, 2))
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try answer(f, w.id)
        XCTAssertEqual(try f.review.introducedToday(), 1)
        f.clock.current = date(2026, 12, 16, 4)
        XCTAssertEqual(try f.review.introducedToday(), 0)
    }

    func testNextDueReturnsEarliestFutureDayAndCount() throws {
        let f = try ReviewFixture.make()
        let a = try f.addWord("a", meaning: "x")
        let b = try f.addWord("b", meaning: "x")
        let c = try f.addWord("c", meaning: "x")
        let past = try f.addWord("past", meaning: "x")
        try insertCard(f, a.id, box: 2, dueAt: date(2026, 12, 18, 4))
        try insertCard(f, b.id, box: 2, dueAt: date(2026, 12, 18, 4))
        try insertCard(f, c.id, box: 3, dueAt: date(2026, 12, 22, 4))
        try insertCard(f, past.id, box: 1, dueAt: date(2026, 12, 14, 4))
        let next = try XCTUnwrap(try f.review.nextDue())
        XCTAssertEqual(next.dueAt, date(2026, 12, 18, 4))
        XCTAssertEqual(next.count, 2)
    }

    func testNextDueIsNilWithoutFutureLearningCards() throws {
        let f = try ReviewFixture.make()
        let a = try f.addWord("a", meaning: "x")
        try insertCard(f, a.id, box: 2, dueAt: date(2026, 12, 18, 4))
        try f.vocabulary.markUnderstood(id: a.id)
        XCTAssertNil(try f.review.nextDue())
    }

    func testReminderBodyAndEstimate() {
        XCTAssertEqual(ReviewCounts(due: 9, newAvailable: 3).reminderBody, "12 cards to review · about 4 min")
        XCTAssertEqual(ReviewCounts(due: 1, newAvailable: 0).reminderBody, "1 card to review · about 1 min")
        XCTAssertEqual(ReviewCounts(due: 0, newAvailable: 0).estimatedMinutes, 0)
    }

    func testMarkLearningAfterUnderstoodResetsCardToBox1DueNow() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try insertCard(f, w.id, box: 4, dueAt: date(2027, 1, 20, 4))
        try f.vocabulary.markUnderstood(id: w.id)
        f.clock.advance(3600)
        try f.vocabulary.markLearning(id: w.id)
        let card = try XCTUnwrap(try f.review.card(vocabularyId: w.id))
        XCTAssertEqual(card.box, 1)
        XCTAssertEqual(card.dueAt, f.clock.current)
    }

    func testRecordRollsBackCardWhenLogInsertFails() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try f.db.execute("DROP TABLE review_log")
        XCTAssertThrowsError(try answer(f, w.id))
        XCTAssertNil(try f.review.card(vocabularyId: w.id))
        // No transaction left open: later work on the same connection still commits.
        let other = try f.addWord("step up", meaning: "tăng cường")
        try f.db.transaction { try f.db.execute("UPDATE vocabulary SET meaning = 'x' WHERE id = \(other.id)") }
        XCTAssertEqual(try f.vocabulary.get(id: other.id)?.meaning, "x")
    }

    func testRecordNeverRollsBackConcurrentWritesFromOtherThreads() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try f.db.execute("DROP TABLE review_log")      // every record() now fails and rolls back
        try f.db.execute("CREATE TABLE side(x INTEGER)")
        let writes = 2_000
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for i in 0..<writes { try? f.db.run("INSERT INTO side(x) VALUES (?)", [.int(Int64(i))]) }
            done.signal()
        }
        for _ in 0..<300 { _ = try? answer(f, w.id) }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(try f.db.queryScalarInt("SELECT COUNT(*) FROM side"), writes)
    }

    func testMarkLearningRollsBackStatusWhenCardResetFails() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try f.vocabulary.markUnderstood(id: w.id)
        try f.db.execute("DROP TABLE review_card")
        XCTAssertThrowsError(try f.vocabulary.markLearning(id: w.id))
        XCTAssertEqual(try f.vocabulary.get(id: w.id)?.status, .understood)
    }

    func testOutOfRangeCardRowsAreClampedWhenRead() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        let high = try f.addWord("step up", meaning: "tăng cường")
        try f.db.run("""
            INSERT INTO review_card (vocabulary_id, box, due_at, introduced_at, review_count, lapse_count)
            VALUES (?, 0, 0, 0, -3, -2), (?, 9, 0, 0, 2, 0)
            """, [.int(w.id), .int(high.id)])

        let card = try XCTUnwrap(try f.review.card(vocabularyId: w.id))
        XCTAssertEqual(card.box, 1)
        XCTAssertEqual(card.reviewCount, 0)
        XCTAssertEqual(card.lapseCount, 0)
        XCTAssertEqual(try f.review.card(vocabularyId: high.id)?.box, 5)
        XCTAssertEqual(try f.review.dueCards().map(\.box), [1, 5])

        // The engine builds the card and records an answer without trapping.
        let engine = ReviewEngine(review: f.review, vocabulary: f.vocabulary, newPerDay: 0)
        try engine.start()
        XCTAssertNotNil(try engine.currentCard())
        let out = try engine.submit(result: .remembered, mode: .choice, autoGraded: true, responseMs: nil)
        XCTAssertEqual(out.card.box, 2)
        XCTAssertEqual(out.card.reviewCount, 1)
    }

    func testMarkLearningOnLearningItemLeavesCardAlone() throws {
        let f = try ReviewFixture.make()
        let w = try f.addWord("phase out", meaning: "loại bỏ dần")
        try insertCard(f, w.id, box: 3, dueAt: date(2026, 12, 22, 4))
        try f.vocabulary.markLearning(id: w.id)
        let card = try XCTUnwrap(try f.review.card(vocabularyId: w.id))
        XCTAssertEqual(card.box, 3)
        XCTAssertEqual(card.dueAt, date(2026, 12, 22, 4))
    }
}
