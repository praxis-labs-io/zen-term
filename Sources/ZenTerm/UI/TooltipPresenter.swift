import AppKit

// Replaces `NSView.toolTip`, so it reproduces the OS dismissal on keypress, focus loss and window close.
final class TooltipPresenter {
    static let shared = TooltipPresenter()
    private init() {}

    private static let gap: CGFloat = ChromeMetrics.Spacing.s6

    private var tooltip: ChromeTooltip?
    // Guards against a stale `mouseExited` from a previous button tearing down a newer tooltip.
    private weak var owner: NSView?
    private var cancelPending: MainClock.Cancel?
    var clock: MainClock = TimerClock()
    private var warmUntil: Date?
    private var keyMonitor: Any?
    private var dismissObservers: [NSObjectProtocol] = []

    func scheduleShow(
        for source: NSView, label: String, shortcut: String?, style: ChromeTooltip.Style = .line
    ) {
        let isWarm = tooltip != nil || warmUntil.map { clock.now < $0 } == true
        teardown()
        owner = source
        if isWarm { return present(for: source, label: label, shortcut: shortcut, style: style, fadesIn: false) }
        cancelPending = clock.schedule(after: Motion.hoverIntent) { [weak self, weak source] in
            guard let self, let source, self.owner === source else { return }
            self.present(for: source, label: label, shortcut: shortcut, style: style)
        }
    }

    // A row whose copy changes under a live tooltip: replace it in place, since re-scheduling would blank it for the delay.
    func relabel(for source: NSView, label: String, shortcut: String?, style: ChromeTooltip.Style) {
        guard owner === source else { return }
        guard tooltip != nil else {
            if cancelPending != nil { scheduleShow(for: source, label: label, shortcut: shortcut, style: style) }
            return
        }
        tooltip?.removeFromSuperview()
        tooltip = nil
        removeDismissTriggers()
        present(for: source, label: label, shortcut: shortcut, style: style, fadesIn: false)
    }

    func hide(for source: NSView) {
        guard owner === source else { return }
        let wasShown = tooltip != nil
        teardown()
        if wasShown { warmUntil = clock.now.addingTimeInterval(Motion.hoverWarmth) }
    }

    private func present(
        for source: NSView, label: String, shortcut: String?, style: ChromeTooltip.Style, fadesIn: Bool = true
    ) {
        guard let window = source.window, let content = window.contentView else { return }
        let tip = ChromeTooltip(label: label, shortcut: shortcut, style: style)
        tip.show(
            in: content, anchor: content.convert(source.bounds, from: source), gap: Self.gap, fadesIn: fadesIn)
        tooltip = tip
        installDismissTriggers(in: window)
    }

    private func teardown() {
        owner = nil
        cancelPending?()
        cancelPending = nil
        tooltip?.dismiss()
        tooltip = nil
        removeDismissTriggers()
    }

    private func removeDismissTriggers() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for dismissObserver in dismissObservers { NotificationCenter.default.removeObserver(dismissObserver) }
        dismissObservers = []
    }

    // A press ends the warm period too, so what it brings under the pointer waits its turn.
    func dismiss() {
        teardown()
        warmUntil = nil
    }

    private func installDismissTriggers(in window: NSWindow) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.teardown()
            return event
        }
        dismissObservers = HoverCardView.windowDismissObservers(in: window) { [weak self] in
            self?.teardown()
        }
    }
}
