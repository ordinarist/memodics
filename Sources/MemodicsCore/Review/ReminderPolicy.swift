import Foundation

/// User-configurable reminder settings plus the fixed reminder constants.
public struct ReminderSettings: Equatable, Sendable {
    public var enabled: Bool
    /// Reminders fire for hours `activeStartHour ..< activeEndHour` (local time).
    public var activeStartHour: Int
    public var activeEndHour: Int

    public static let maxPerDay = 3
    public static let minimumGap: TimeInterval = 3 * 3600
    public static let snoozeInterval: TimeInterval = 3600
    public static let quietAfterSession: TimeInterval = 3600
    public static let evaluationInterval: TimeInterval = 15 * 60

    public init(enabled: Bool = true, activeStartHour: Int = 9, activeEndHour: Int = 22) {
        self.enabled = enabled
        self.activeStartHour = activeStartHour
        self.activeEndHour = activeEndHour
    }
}

/// Persisted reminder bookkeeping, stored as JSON by the app.
public struct ReminderState: Equatable, Codable, Sendable {
    public static let maxRecordedSends = 10

    public var sentAt: [Date]
    public var snoozedUntil: Date?
    public var lastSessionEndedAt: Date?

    public init() {
        sentAt = []
        snoozedUntil = nil
        lastSessionEndedAt = nil
    }

    /// Records a sent reminder, keeping only the most recent `maxRecordedSends`.
    /// Clears any snooze: the snoozed reminder has now been delivered.
    public mutating func recordSent(at date: Date) {
        snoozedUntil = nil
        sentAt.append(date)
        if sentAt.count > Self.maxRecordedSends {
            sentAt.removeFirst(sentAt.count - Self.maxRecordedSends)
        }
    }
}

/// Pure decision: should a "cards to review" notification fire now?
///
/// An elapsed snooze ("Later") waives the minimum gap once, so the user is reminded again about
/// an hour later; every other rule (enabled, cards waiting, active hours, quiet after a session,
/// window open, max per calendar day) still applies.
public enum ReminderPolicy {
    public static func shouldRemind(now: Date, cardsToReview: Int, reviewWindowOpen: Bool,
                                    settings: ReminderSettings, state: ReminderState,
                                    calendar: Calendar) -> Bool {
        guard settings.enabled, cardsToReview > 0, !reviewWindowOpen else { return false }

        let hour = calendar.component(.hour, from: now)
        guard hour >= settings.activeStartHour, hour < settings.activeEndHour else { return false }

        if let snoozedUntil = state.snoozedUntil, now < snoozedUntil { return false }
        let snoozeElapsed = state.snoozedUntil != nil
        if let sessionEnded = state.lastSessionEndedAt,
           now < sessionEnded.addingTimeInterval(ReminderSettings.quietAfterSession) {
            return false
        }
        if !snoozeElapsed, let lastSent = state.sentAt.max(),
           now < lastSent.addingTimeInterval(ReminderSettings.minimumGap) {
            return false
        }

        let sentToday = state.sentAt.filter { calendar.isDate($0, inSameDayAs: now) }.count
        return sentToday < ReminderSettings.maxPerDay
    }
}
