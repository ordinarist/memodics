import XCTest
@testable import MemodicsCore

final class LeitnerScheduleTests: XCTestCase {
    func testIntervals() {
        XCTAssertEqual((1...5).map(LeitnerSchedule.intervalDays(forBox:)), [1, 3, 7, 16, 35])
    }
    func testRememberedPromotesAndBox5Graduates() {
        XCTAssertTrue(LeitnerSchedule.next(box: 1, result: .remembered) == (2, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 4, result: .remembered) == (5, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 5, result: .remembered) == (5, true))
    }
    func testForgotResetsToBox1() {
        XCTAssertTrue(LeitnerSchedule.next(box: 4, result: .forgot) == (1, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 5, result: .forgot) == (1, false))
    }
    func testRolloverAt0400() {
        let c = utcCalendar
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 3, 59), calendar: c), date(2026, 12, 14, 4))
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 4, 0), calendar: c), date(2026, 12, 15, 4))
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 23, 59), calendar: c), date(2026, 12, 15, 4))
    }
    func testDueDateIs0400OfTargetDay() {
        let c = utcCalendar
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 12, 15, 23, 30), calendar: c), date(2026, 12, 16, 4))
        // 03:30 still belongs to the previous review day.
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 12, 16, 3, 30), calendar: c), date(2026, 12, 16, 4))
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 35, from: date(2026, 12, 15, 10), calendar: c), date(2027, 1, 19, 4))
    }
    func testRolloverOnDSTSpringForwardDay() {
        var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-03-08: clocks jump 02:00 → 03:00 local.
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 3, 8, 12, in: ny), calendar: ny), date(2026, 3, 8, 4, in: ny))
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 3, 7, 22, in: ny), calendar: ny), date(2026, 3, 8, 4, in: ny))
        // 04:10 local on the spring-forward day is only 3 elapsed hours after midnight.
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 3, 8, 4, 10, in: ny), calendar: ny), date(2026, 3, 8, 4, in: ny))
    }
}
