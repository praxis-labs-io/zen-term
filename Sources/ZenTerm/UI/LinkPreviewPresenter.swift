import AppKit

final class LinkPreviewPresenter {
    static let shared = LinkPreviewPresenter()
    private init() {}

    private static let gap: CGFloat = ChromeMetrics.Spacing.s12

    private var preview: LinkPreviewView?
    private var hover = LinkPreviewHover()
    private var dismissObservers: [NSObjectProtocol] = []
    private var ownerWatch: Any?

    func update(_ url: String?, near source: NSView) {
        dispatchPrecondition(condition: .onQueue(.main))
        switch hover.hover(url, from: source) {
        case .keep: return
        case .hide: teardown()
        case .show(let url): show(url, near: source)
        }
    }

    private func show(_ url: String, near source: NSView) {
        removePreview()
        guard let window = source.window, let content = window.contentView else { return hover.end() }
        let card = LinkPreviewView(url: url)
        let pointer = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        card.show(in: content, anchor: NSRect(origin: pointer, size: .zero), gap: Self.gap)
        preview = card
        installDismissTriggers(in: window)
    }

    func dismiss() { teardown() }

    func dismissIfOwnerDetached() {
        guard let preview else { return }
        let ownerIsLive =
            hover.owner.map { $0.window === preview.window && !$0.isHiddenOrHasHiddenAncestor } ?? false
        if !ownerIsLive { teardown() }
    }

    private func teardown() {
        hover.end()
        removePreview()
    }

    private func removePreview() {
        preview?.dismiss()
        preview = nil
        if let ownerWatch { NSEvent.removeMonitor(ownerWatch) }
        ownerWatch = nil
        for dismissObserver in dismissObservers { NotificationCenter.default.removeObserver(dismissObserver) }
        dismissObservers = []
    }

    /// Dismisses on deactivation: AppKit can drop the tracking exit, so libghostty never clears.
    private func installDismissTriggers(in window: NSWindow) {
        dismissObservers = HoverCardView.windowDismissObservers(in: window) { [weak self] in
            self?.teardown()
        }
        ownerWatch = NSEvent.addLocalMonitorForEvents(
            matching: [
                .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown,
                .flagsChanged, .scrollWheel,
            ]
        ) { [weak self] event in
            self?.dismissIfOwnerDetached()
            return event
        }
    }
}
