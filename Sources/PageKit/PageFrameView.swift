import AppKit

// A web pane's view: it makes its web view the first time it enters a window, so a hidden tab costs none.
final class PageFrameView: NSView {
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }

    func fill(with view: NSView, below sibling: NSView? = nil) {
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view, positioned: .below, relativeTo: sibling)
    }
}
