import XCTest
@testable import MemodicsCore

final class ReminderPolicyTests: XCTestCase {
    private let base = date(2026, 12, 15, 10)          // within 09–22

    private func remind(now: Date? = nil, cards: Int = 5, settings: ReminderSettings = ReminderSettings(),
                        state: ReminderState = ReminderState(), open: Bool = false) -> Bool {
        ReminderPolicy.shouldRemind(now: now ?? base, cardsToReview: cards, reviewWindowOpen: open,
                                    settings: settings, state: state, calendar: utcCalendar)
    }

    private func state(sent: [Date] = [], snoozedUntil: Date? = nil, lastSessionEndedAt: Date? = nil) -> ReminderState {
        var state = ReminderState()
        state.sentAt = sent
        state.snoozedUntil = snoozedUntil
        state.lastSessionEndedAt = lastSessionEndedAt
        return state
    }

    func testFiresWhenAllConditionsHold() { XCTAssertTrue(remind()) }

    func testNotWhenDisabled() {
        XCTAssertFalse(remind(settings: ReminderSettings(enabled: false)))
    }

    func testNotWhenNothingToReview() { XCTAssertFalse(remind(cards: 0)) }

    func testRespectsActiveHours() {
        XCTAssertFalse(remind(now: date(2026, 12, 15, 8, 59)))
        XCTAssertTrue(remind(now: date(2026, 12, 15, 9, 0)))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 22, 0)))
    }

    func testMaxThreePerCalendarDay() {
        let today = [date(2026, 12, 15, 9), date(2026, 12, 15, 12, 30), date(2026, 12, 15, 16)]
        XCTAssertFalse(remind(now: date(2026, 12, 15, 21), state: state(sent: today)))

        let yesterday = [date(2026, 12, 14, 9), date(2026, 12, 14, 12, 30), date(2026, 12, 14, 16)]
        XCTAssertTrue(remind(now: date(2026, 12, 15, 21), state: state(sent: yesterday)))
    }

    func testMinimumGapThreeHours() {
        let lastSent = state(sent: [date(2026, 12, 15, 7, 30)])
        XCTAssertFalse(remind(now: date(2026, 12, 15, 10, 0), state: lastSent))
        XCTAssertTrue(remind(now: date(2026, 12, 15, 10, 31), state: lastSent))
    }

    func testMinimumGapUsesLatestSentNotLast() {
        // Not sorted: 07:30 is the latest but is listed first, so `.last` (05:00) would wrongly allow firing at 10:00.
        let unsorted = state(sent: [date(2026, 12, 15, 7, 30), date(2026, 12, 15, 5)])
        XCTAssertFalse(remind(now: date(2026, 12, 15, 10, 0), state: unsorted))
        XCTAssertTrue(remind(now: date(2026, 12, 15, 10, 31), state: unsorted))
    }

    func testSnooze() {
        let snoozed = state(snoozedUntil: date(2026, 12, 15, 10, 30))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 10, 0), state: snoozed))
        XCTAssertTrue(remind(now: date(2026, 12, 15, 10, 30), state: snoozed))
    }

    func testElapsedSnoozeWaivesTheMinimumGapOnce() {
        var s = state(sent: [date(2026, 12, 15, 10)], snoozedUntil: date(2026, 12, 15, 11, 5))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 0), state: s))
        XCTAssertTrue(remind(now: date(2026, 12, 15, 11, 5), state: s))     // 3 h gap waived

        s.recordSent(at: date(2026, 12, 15, 11, 5))
        XCTAssertNil(s.snoozedUntil)
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 20), state: s))   // gap applies again
        XCTAssertTrue(remind(now: date(2026, 12, 15, 14, 5), state: s))
    }

    func testSnoozedReminderStillRespectsOtherRules() {
        let threeToday = [date(2026, 12, 15, 9), date(2026, 12, 15, 12), date(2026, 12, 15, 15)]
        XCTAssertFalse(remind(now: date(2026, 12, 15, 16, 5),
                              state: state(sent: threeToday, snoozedUntil: date(2026, 12, 15, 16))))
        let snoozed = state(sent: [date(2026, 12, 15, 10)], snoozedUntil: date(2026, 12, 15, 11))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 5),
                              state: state(sent: [date(2026, 12, 15, 10)], snoozedUntil: date(2026, 12, 15, 11),
                                           lastSessionEndedAt: date(2026, 12, 15, 10, 30))))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 5), state: snoozed, open: true))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 5), cards: 0, state: snoozed))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 11, 5), settings: ReminderSettings(enabled: false), state: snoozed))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 22, 5), state: state(sent: [date(2026, 12, 15, 21)],
                                                                         snoozedUntil: date(2026, 12, 15, 22))))
    }

    func testQuietAfterSessionAndWhileWindowOpen() {
        let session = state(lastSessionEndedAt: date(2026, 12, 15, 9, 30))
        XCTAssertFalse(remind(now: date(2026, 12, 15, 10, 0), state: session))
        XCTAssertFalse(remind(open: true))
    }

    func testRecordSentKeepsLastTen() {
        var state = ReminderState()
        for minute in 0..<12 {
            state.recordSent(at: base.addingTimeInterval(TimeInterval(minute * 60)))
        }
        XCTAssertEqual(state.sentAt.count, 10)
        XCTAssertEqual(state.sentAt.first, base.addingTimeInterval(2 * 60))
        XCTAssertEqual(state.sentAt.last, base.addingTimeInterval(11 * 60))
    }
}
