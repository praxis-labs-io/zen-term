import AppKit

protocol HoverCovering: NSWindow {
    var hoverCover: NSView? { get }
    var onUncovered: (() -> Void)? { get set }
}

extension HoverCovering {
    func tellCoveredControls() {
        for host in contentView?.descendants(ofType: (any HoverSuppressing).self) ?? [] { host.hoverCoverDidChange() }
    }
}
