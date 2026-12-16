import AppKit
import MemodicsCore

/// Schedules and posts the gentle "N cards to review" reminder.
///
/// The decision itself lives in Core (`ReminderPolicy.shouldRemind`); this class
/// only gathers inputs (settings, counts, window state, persisted bookkeeping),
/// posts the notification and persists the bookkeeping. No network is involved.
/// Nothing here throws: failures are logged and the app keeps running (SPEC §24).
@MainActor
final class ReminderController {

    static let stateKey = "reviewReminderState"
    /// Delay before the first evaluation after launch, so the launch-time
    /// notification authorization status is known.
    static let firstEvaluationDelay: TimeInterval = 60

    private let settings: SettingsStore
    private let counts: () -> ReviewCounts?
    private let notifier: UserNotifier
    private let isReviewWindowOpen: () -> Bool
    private let logger: Logging
    private let defaults: UserDefaults

    private var timer: Timer?
    private var firstEvaluationTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    init(settings: SettingsStore,
         counts: @escaping () -> ReviewCounts?,
         notifier: UserNotifier,
         isReviewWindowOpen: @escaping () -> Bool,
         logger: Logging,
         defaults: UserDefaults = .standard) {
        self.settings = settings
        self.counts = counts
        self.notifier = notifier
        self.isReviewWindowOpen = isReviewWindowOpen
        self.logger = logger
        self.defaults = defaults
    }

    /// Starts the periodic evaluation, the wake observer and the first
    /// evaluation 60 s after launch. Calling it again is a no-op.
    func start() {
        guard timer == nil else { return }

        let repeating = Timer(timeInterval: ReminderSettings.evaluationInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate() }
        }
        RunLoop.main.add(repeating, forMode: .common)
        timer = repeating

        let first = Timer(timeInterval: Self.firstEvaluationDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.evaluate() }
        }
        RunLoop.main.add(first, forMode: .common)
        firstEvaluationTimer = first

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.logger.info("Reminders: evaluating after wake")
                self?.evaluate()
            }
        }
        logger.info("Reminders: started (every \(Int(ReminderSettings.evaluationInterval)) s, "
                    + "first evaluation in \(Int(Self.firstEvaluationDelay)) s)")
    }

    /// Decides whether to post a reminder now and, if so, posts it. Never throws.
    func evaluate() {
        // Keep authorization fresh; it updates asynchronously, so this
        // evaluation uses the last known value (the next one sees the new one).
        notifier.refreshAuthorizationStatus()

        let reminderSettings = settings.reminderSettings()
        guard reminderSettings.enabled else {
            logger.info("Reminders: skipped (disabled)")
            return
        }
        guard let counts = counts() else {
            logger.info("Reminders: skipped (review counts unavailable)")
            return
        }

        let now = Date()
        var state = loadState()
        let windowOpen = isReviewWindowOpen()
        let should = ReminderPolicy.shouldRemind(
            now: now, cardsToReview: counts.total, reviewWindowOpen: windowOpen,
            settings: reminderSettings, state: state, calendar: Calendar.autoupdatingCurrent)
        guard should else {
            logger.info("Reminders: not due (cards=\(counts.total), windowOpen=\(windowOpen))")
            return
        }

        if notifier.notifyReviewDue(body: counts.reminderBody) {
            state.recordSent(at: now)
            saveState(state)
            logger.info("Reminders: sent \"\(counts.reminderBody)\" "
                        + "(\(state.sentAt.filter { Calendar.autoupdatingCurrent.isDate($0, inSameDayAs: now) }.count) today)")
        } else {
            logger.info("Reminders: notification not delivered; not recorded")
        }
    }

    /// "Later": no reminder for `ReminderSettings.snoozeInterval`.
    func snooze() {
        var state = loadState()
        let until = Date().addingTimeInterval(ReminderSettings.snoozeInterval)
        state.snoozedUntil = until
        saveState(state)
        logger.info("Reminders: snoozed until \(until)")
    }

    /// A review session ended: stay quiet for `ReminderSettings.quietAfterSession`.
    func sessionEnded() {
        var state = loadState()
        state.lastSessionEndedAt = Date()
        saveState(state)
        logger.info("Reminders: review session ended; quiet for \(Int(ReminderSettings.quietAfterSession)) s")
    }

    // MARK: - Persistence

    private func loadState() -> ReminderState {
        guard let data = defaults.data(forKey: Self.stateKey) else { return ReminderState() }
        do {
            return try JSONDecoder().decode(ReminderState.self, from: data)
        } catch {
            logger.error("Reminders: state unreadable, starting fresh: \(error)")
            return ReminderState()
        }
    }

    private func saveState(_ state: ReminderState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.stateKey)
        } catch {
            logger.error("Reminders: could not save state: \(error)")
        }
    }
}
