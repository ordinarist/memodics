import XCTest
@testable import MemodicsCore

final class ReviewSessionTests: XCTestCase {
    func testDueThenNew() {
        var s = ReviewSession(dueIds: [1, 2], newIds: [9])
        XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 1, isNew: false, isRelearn: false))
        s.advance(after: .remembered); s.advance(after: .remembered)
        XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 9, isNew: true, isRelearn: false))
    }

    func testForgotAppendsOneRelearnAtEnd() {
        var s = ReviewSession(dueIds: [1, 2], newIds: [])
        s.advance(after: .forgot)                      // 1 forgot
        s.advance(after: .remembered)                  // 2
        XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 1, isNew: false, isRelearn: true))
        s.advance(after: .forgot)                      // relearn forgot → no further repeat
        XCTAssertTrue(s.isFinished)
        XCTAssertEqual(s.answeredCount, 3)
    }

    func testForgotNewCardRelearnIsNotNew() {
        var s = ReviewSession(dueIds: [], newIds: [9])
        s.advance(after: .forgot)
        XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 9, isNew: false, isRelearn: true))
    }

    func testAppendNewAfterFinishAndTracksQueuedNewIds() {
        var s = ReviewSession(dueIds: [], newIds: [9]); s.advance(after: .remembered)
        XCTAssertTrue(s.isFinished)
        s.appendNew([10, 11])
        XCTAssertEqual(s.current?.vocabularyId, 10)
        XCTAssertEqual(s.queuedNewIds, [9, 10, 11])
    }

    func testAppendNewSkipsIdsAlreadyQueued() {
        var s = ReviewSession(dueIds: [], newIds: [9, 10])
        s.appendNew([10, 11])
        XCTAssertEqual(s.queuedNewIds, [9, 10, 11])
        s.advance(after: .remembered); s.advance(after: .remembered)
        XCTAssertEqual(s.current?.vocabularyId, 11)
    }

    func testAdvanceWhenFinishedIsNoOp() {
        var s = ReviewSession(dueIds: [], newIds: [])
        XCTAssertTrue(s.isFinished)
        s.advance(after: .forgot)
        XCTAssertTrue(s.isFinished)
        XCTAssertEqual(s.answeredCount, 0)
        XCTAssertNil(s.current)
    }

    func testSkipAdvancesWithoutCountingOrRelearn() {
        var s = ReviewSession(dueIds: [1, 2], newIds: [])
        s.skip()
        XCTAssertEqual(s.current?.vocabularyId, 2)
        XCTAssertEqual(s.answeredCount, 0)
        s.advance(after: .remembered)
        XCTAssertTrue(s.isFinished)
        XCTAssertEqual(s.answeredCount, 1)
    }

    func testSkipWhenFinishedIsNoOp() {
        var s = ReviewSession(dueIds: [], newIds: [])
        s.skip()
        XCTAssertTrue(s.isFinished)
        XCTAssertEqual(s.answeredCount, 0)
    }
}
