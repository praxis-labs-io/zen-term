import AppKit

// A page's view: it makes its web view the first time it enters a window, so a hidden tab costs none. The page fills
// it, or lays out at `viewport` from the top left, drawn smaller when that is larger than this view.
final class PageFrameView: NSView {
    var onWindow: (() -> Void)?
    var viewport: NSSize? {
        didSet { if viewport != oldValue { place() } }
    }
    var pageFrame: NSRect { viewport.map { NSRect(origin: .zero, size: $0) } ?? bounds }
    private weak var page: NSView?
    // Its bounds are the page's size and its frame the size drawn, so the page never learns its scale.
    private let scaler = NSView()
    private var animationHost: PageAnimationHost?
    private var animatingCalls = 0

    override var isFlipped: Bool { true }
    // A page smaller than its pane leaves this view bare, where a press would otherwise move the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
        seat()
    }

    // Until `endAnimating`, the page is in `window` while this view is in none, and back here whenever it is in one.
    func beginAnimating(in window: NSWindow) {
        animatingCalls += 1
        guard animationHost == nil, let content = window.contentView else { return }
        let host = PageAnimationHost()
        content.addSubview(host, positioned: .below, relativeTo: nil)
        animationHost = host
        seat()
    }

    func endAnimating() {
        animatingCalls -= 1
        guard animatingCalls == 0, let host = animationHost else { return }
        animationHost = nil
        seat()
        host.removeFromSuperview()
    }

    private func seat() {
        guard page != nil else { return }
        let seat = window == nil ? animationHost ?? self : self
        guard scaler.superview !== seat else { return }
        seat.addSubview(scaler, positioned: .below, relativeTo: nil)
        if seat === self { place() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if viewport != nil || animationHost != nil { place() }
    }

    func show(_ page: NSView, below sibling: NSView? = nil) {
        self.page = page
        place()
        scaler.addSubview(page)
        addSubview(scaler, positioned: .below, relativeTo: sibling)
    }

    static func scale(fitting viewport: NSSize, in pane: NSSize) -> CGFloat {
        guard pane.width > 0, pane.height > 0 else { return 1 }
        return min(1, pane.width / viewport.width, pane.height / viewport.height)
    }

    private func place() {
        let size = pageFrame.size
        let scale = viewport.map { Self.scale(fitting: $0, in: bounds.size) } ?? 1
        let resizing: NSView.AutoresizingMask = viewport == nil ? [.width, .height] : []
        page?.autoresizingMask = []
        scaler.autoresizingMask = resizing
        scaler.frame = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        scaler.setBoundsSize(size)
        page?.frame = pageFrame
        page?.autoresizingMask = resizing
    }
}
