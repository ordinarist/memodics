// Sources/Memodics/App/UserNotifier.swift
import AppKit
import UserNotifications
import MemodicsCore

/// Presents short user-facing status/error messages. Mockable so AppDelegate
/// routing can be tested without the real notification center. Main-actor
/// isolated: presenting feedback always touches AppKit on the main thread.
@MainActor
protocol Notifying {
    func notify(title: String, body: String)
}

/// Posts native macOS banners via UNUserNotificationCenter when they're actually
/// available, and otherwise routes to a visible fallback.
///
/// Native notifications work for ad-hoc-signed builds, but only when the app is
/// installed in an Applications folder and registered with LaunchServices; a
/// copy launched from elsewhere (e.g. `build/` or `/tmp`) is refused with
/// "Notifications are not allowed". Unbundled runs (`swift run`) can't use the
/// notification center at all. When authorization is missing, status messages
/// fall back to the HUD so the user always sees feedback (SPEC §24); review
/// reminders (`notifyReviewDue`) never use the HUD and report `false` instead.
/// Never throws to the caller.
@MainActor
final class UserNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate {

    static let reviewCategory = "REVIEW_DUE"
    static let reviewNowAction = "REVIEW_NOW"
    static let laterAction = "LATER"

    /// UNUserNotificationCenter.current() traps unless the process is a proper
    /// app bundle. Detect that up front and route around it when unbundled.
    private let isBundledApp = Bundle.main.bundleURL.pathExtension == "app"

    /// `true` once the system reports notifications as allowed; `nil` until the
    /// first authorization status has been read.
    private(set) var notificationsAllowed: Bool?

    /// Visible surface used for status messages when native banners aren't available.
    private let fallback: Notifying
    private let logger: Logging

    /// Invoked for the "Review now" action and a plain banner click.
    var onReviewNow: (() -> Void)?
    /// Invoked for the "Later" action.
    var onLater: (() -> Void)?

    init(fallback: Notifying, logger: Logging) {
        self.fallback = fallback
        self.logger = logger
        super.init()
        guard isBundledApp else {
            logger.info("Notifications: not running from an app bundle; using fallback only")
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reviewNow = UNNotificationAction(identifier: Self.reviewNowAction,
                                             title: "Review now", options: [.foreground])
        let later = UNNotificationAction(identifier: Self.laterAction,
                                         title: "Later", options: [])
        let category = UNNotificationCategory(identifier: Self.reviewCategory,
                                              actions: [reviewNow, later],
                                              intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        logger.info("Notifications: delegate set, category \(Self.reviewCategory) registered "
                    + "(actions \(Self.reviewNowAction), \(Self.laterAction))")
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            Task { @MainActor in
                self?.logger.info("Notifications: requestAuthorization granted=\(granted) "
                                  + "error=\(error.map { "\($0)" } ?? "none")")
                self?.refreshAuthorizationStatus()
            }
        }
    }

    /// Re-reads the system authorization status (the user may have changed it in
    /// System Settings) and updates `notificationsAllowed`.
    func refreshAuthorizationStatus() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                guard let self else { return }
                self.logger.info("Notifications: authorizationStatus=\(status.rawValue) "
                                 + "(\(Self.describe(status)))")
                self.notificationsAllowed = status == .authorized || status == .provisional
            }
        }
    }

    func notify(title: String, body: String) {
        guard isBundledApp, notificationsAllowed == true else {
            fallback.notify(title: title, body: body)
            return
        }
        post(title: title, body: body, category: nil) { [weak self] ok in
            // Delivery failed after all: still show something visible.
            if !ok { self?.fallback.notify(title: title, body: body) }
        }
    }

    /// Posts the review-due reminder with "Review now" / "Later" actions. Returns
    /// `false` (without using the HUD) when notifications aren't authorized.
    @discardableResult
    func notifyReviewDue(body: String) -> Bool {
        guard isBundledApp, notificationsAllowed == true else {
            logger.info("Notifications: review reminder skipped (allowed=\(notificationsAllowed.map { "\($0)" } ?? "unknown"))")
            return false
        }
        post(title: "Memodics", body: body, category: Self.reviewCategory) { _ in }
        return true
    }

    private func post(title: String, body: String, category: String?,
                      completion: @escaping @MainActor (Bool) -> Void) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let category { content.categoryIdentifier = category }
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.logger.error("Notifications: add(\(title)) failed: \(error)")
                } else {
                    self?.logger.info("Notifications: add(\(title)) ok")
                }
                completion(error == nil)
            }
        }
    }

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        case .ephemeral: return "ephemeral"
        @unknown default: return "unknown"
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show banners even while Memodics is the active app (it is a menu-bar app,
    /// so it is rarely "foreground", but the system asks regardless).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        await MainActor.run { self.handle(action: action, category: category) }
    }

    private func handle(action: String, category: String) {
        // Only review reminders route to the review callbacks; a click on a
        // status banner (no category) must not open the review window.
        guard category == Self.reviewCategory else {
            logger.info("Notifications: ignored action \(action) on non-review notification")
            return
        }
        switch action {
        case Self.reviewNowAction, UNNotificationDefaultActionIdentifier:
            logger.info("Notifications: action \(action) -> onReviewNow")
            onReviewNow?()
        case Self.laterAction:
            logger.info("Notifications: action \(action) -> onLater")
            onLater?()
        default:
            logger.info("Notifications: ignored action \(action)")
        }
    }
}
