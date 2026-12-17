import Foundation

public enum ReviewResult: String, Codable, Sendable {
    case remembered
    case forgot
}

/// Pure Leitner box / review-day math. Review days roll over at 04:00 local time.
public enum LeitnerSchedule {
    public static let intervalsInDays = [1, 3, 7, 16, 35]
    public static let maxBox = 5
    public static let rolloverHour = 4

    /// Days until the next review for a card sitting in `box` (clamped to 1...maxBox).
    public static func intervalDays(forBox box: Int) -> Int {
        intervalsInDays[min(max(box, 1), maxBox) - 1]
    }

    /// `graduated` is true when a card in the top box is remembered again.
    public static func next(box: Int, result: ReviewResult) -> (box: Int, graduated: Bool) {
        switch result {
        case .forgot:
            return (1, false)
        case .remembered:
            return box >= maxBox ? (maxBox, true) : (box + 1, false)
        }
    }

    /// The 04:00 instant that starts the review day containing `date`.
    public static func reviewDayStart(for date: Date, calendar: Calendar) -> Date {
        // Anchor on wall-clock 04:00 (not "-4 elapsed hours", which misfires around DST changes).
        func rollover(on day: Date) -> Date {
            calendar.date(bySettingHour: rolloverHour, minute: 0, second: 0, of: day) ?? day
        }
        let todayStart = rollover(on: calendar.startOfDay(for: date))
        if date >= todayStart { return todayStart }
        let previous = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: date)) ?? date
        return rollover(on: previous)
    }

    /// 04:00 on the review day `days` after the one containing `now`.
    public static func dueDate(afterDays days: Int, from now: Date, calendar: Calendar) -> Date {
        let start = reviewDayStart(for: now, calendar: calendar)
        let target = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return calendar.date(bySettingHour: rolloverHour, minute: 0, second: 0, of: target) ?? target
    }
}
