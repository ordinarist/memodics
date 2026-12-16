import AppKit
import SwiftUI
import MemodicsCore

/// Lazily-created window hosting the vocabulary dashboard. SPEC §19.
@MainActor
final class DashboardWindowController {
    private var window: NSWindow?
    private let model: DashboardViewModel

    init(environment: AppEnvironment) {
        self.model = DashboardViewModel(environment: environment)
    }

    func show() {
        model.reload()
        if window == nil {
            let hosting = NSHostingController(rootView: DashboardView(model: model))
            let win = NSWindow(contentViewController: hosting)
            win.title = "Memodics — Vocabulary"
            win.setContentSize(NSSize(width: 820, height: 520))
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.isReleasedWhenClosed = false
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Lazily-created settings window. SPEC §23.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: SettingsStore
    private let onProviderChanged: () -> Void
    private let accessibilityTrusted: () -> Bool
    private let onOpenAccessibility: () -> Void

    init(settings: SettingsStore,
         onProviderChanged: @escaping () -> Void,
         accessibilityTrusted: @escaping () -> Bool,
         onOpenAccessibility: @escaping () -> Void) {
        self.settings = settings
        self.onProviderChanged = onProviderChanged
        self.accessibilityTrusted = accessibilityTrusted
        self.onOpenAccessibility = onOpenAccessibility
    }

    func show() {
        if window == nil {
            let view = SettingsView(settings: settings,
                                    onProviderChanged: onProviderChanged,
                                    accessibilityTrusted: accessibilityTrusted(),
                                    onOpenAccessibility: onOpenAccessibility)
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.title = "Memodics — Settings"
            win.styleMask = [.titled, .closable]
            win.isReleasedWhenClosed = false
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Window that closes on Esc even when no SwiftUI shortcut claims the key.
private final class ReviewWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

/// Hosts the review window. Showing it starts a fresh session unless a session from the
/// current review day is still in progress, in which case the window is just brought forward.
@MainActor
final class ReviewWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model: ReviewViewModel

    init(environment: AppEnvironment,
         settings: SettingsStore,
         notificationsAllowed: @escaping () -> Bool?,
         onOpenNotificationSettings: @escaping () -> Void,
         onSessionEnded: @escaping () -> Void,
         logger: Logging) {
        self.model = ReviewViewModel(environment: environment, settings: settings,
                                     notificationsAllowed: notificationsAllowed,
                                     onOpenNotificationSettings: onOpenNotificationSettings,
                                     onSessionEnded: onSessionEnded,
                                     logger: logger)
        super.init()
    }

    var isOpen: Bool { (window?.isVisible ?? false) || (window?.isMiniaturized ?? false) }

    /// The window is open on a session that is still in progress today. A finished
    /// ("Done for now") or stale session left open does not count, so it neither
    /// suppresses reminders nor survives the next `show()`.
    var isSessionInProgress: Bool { isOpen && model.isInProgress() }

    func show() {
        if !isSessionInProgress { model.start() }
        if window == nil {
            let view = ReviewView(model: model, onClose: { [weak self] in self?.window?.performClose(nil) })
            let hosting = NSHostingController(rootView: view)
            let win = ReviewWindow(contentViewController: hosting)
            win.title = "Memodics — Review"
            win.setContentSize(NSSize(width: 560, height: 440))
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.reportSessionEndIfNeeded()
    }
}
