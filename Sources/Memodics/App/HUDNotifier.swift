import AppKit

/// Shows a brief, self-dismissing on-screen message panel near the menu bar.
///
/// Used for every lookup status message (via `UserNotifier.notify`): unlike a
/// native banner it can't be silenced by Focus / Do Not Disturb and doesn't pile
/// up in Notification Center, so lookup feedback is always visible (SPEC §24).
/// Native notifications are reserved for review reminders.
@MainActor
final class HUDNotifier: Notifying {

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func notify(title: String, body: String) {
        dismissTask?.cancel()
        panel?.orderOut(nil)
        panel = nil

        let panel = Self.makePanel(title: title, body: body)
        position(panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel
        scheduleDismiss(panel)
    }

    // MARK: - Building

    private static func makePanel(title: String, body: String) -> NSPanel {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.textColor = .white

        let bodyLabel = NSTextField(wrappingLabelWithString: body)
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.textColor = .white
        bodyLabel.preferredMaxLayoutWidth = 300

        let stack = NSStackView(views: [titleLabel, bodyLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let visual = NSVisualEffectView()
        visual.material = .hudWindow
        visual.state = .active
        visual.blendingMode = .behindWindow
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 10
        visual.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            stack.topAnchor.constraint(equalTo: visual.topAnchor),
            stack.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
        ])

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 64),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = visual
        panel.layoutIfNeeded()
        panel.setContentSize(visual.fittingSize)
        return panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let vf = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 16,
                                     y: vf.maxY - size.height - 16))
    }

    private func scheduleDismiss(_ panel: NSPanel) {
        // A main-actor Task keeps every access to `panel`/`self.panel` on the
        // main actor, avoiding the Sendable-closure data races that a
        // DispatchWorkItem + animation completion handler would introduce.
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            // Implicit animation proxy (avoids the async runAnimationGroup
            // overload the compiler would pick inside this async context).
            panel.animator().alphaValue = 0
            try? await Task.sleep(nanoseconds: 300_000_000)
            panel.orderOut(nil)
            if self?.panel === panel { self?.panel = nil }
        }
    }
}
