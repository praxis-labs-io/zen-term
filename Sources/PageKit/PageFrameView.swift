import AppKit

// A page's view: it makes its web view the first time it enters a window, so a hidden tab costs none. The page fills
// it, or keeps `viewport` from the top left.
final class PageFrameView: NSView {
    var onWindow: (() -> Void)?
    var viewport: NSSize? {
        didSet { if viewport != oldValue { place() } }
    }
    var pageFrame: NSRect { viewport.map { NSRect(origin: .zero, size: $0) } ?? bounds }
    private weak var page: NSView?

    override var isFlipped: Bool { true }
    // A page smaller than its pane leaves this view bare, where a press would otherwise move the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }

    func show(_ page: NSView, below sibling: NSView? = nil) {
        self.page = page
        place()
        addSubview(page, positioned: .below, relativeTo: sibling)
    }

    private func place() {
        page?.frame = pageFrame
        page?.autoresizingMask = viewport == nil ? [.width, .height] : []
    }
}
