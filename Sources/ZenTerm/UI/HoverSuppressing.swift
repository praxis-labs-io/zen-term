import AppKit

// Cards and menus are sibling views, not windows, so the views they cover keep getting their tracking area's events.
protocol HoverSuppressing: NSView {
    var isHoverSuppressed: Bool { get }
    func setHoverSuppressed(_ suppressed: Bool)
    func hoverCoverDidChange()
    // Only redraws: hover is still the pointer's, and some is set by code that re-deriving it from the pointer would wipe.
    func pointerRestDidChange()
    // A row that moves under a still cursor never gets `mouseExited`, so hover sticks on every row that passed under it.
    func refreshHover()
}

protocol HoverCovering: NSWindow {
    var hoverCover: NSView? { get }
    var onUncovered: (() -> Void)? { get set }
}

extension HoverCovering {
    func tellCoveredControls() {
        for host in contentView?.descendants(ofType: (any HoverSuppressing).self) ?? [] { host.hoverCoverDidChange() }
    }
}

extension NSView {
    func descendants<T>(ofType type: T.Type) -> [T] {
        let own = (self as? T).map { [$0] } ?? []
        return own + subviews.flatMap { $0.descendants(ofType: type) }
    }

    var pointerIsInside: Bool {
        guard let window, window.isKeyWindow else { return false }
        return convert(bounds, to: nil).contains(window.mouseLocationOutsideOfEventStream)
    }
}
