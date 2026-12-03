import AppKit

// The hover, keyboard focus, eased fill and focus ring every chrome control shares, for `ControlView` and `AppButton`.
@MainActor
final class ControlState {
    private unowned let host: NSView
    private let hoverChanged: () -> Void
    private let focusChanged: () -> Void
    private var trackingArea: NSTrackingArea?
    // Hover set by code (a gallery sample, a strip's own pointer sweep) is not the pointer's to clear.
    private var hoverFollowsPointer = false
    private(set) var isHovered = false
    private(set) var hasKeyboardFocus = false
    private var isOwnerSuppressed = false
    private var accentRing: CALayer?

    var isHoverSuppressed: Bool { isOwnerSuppressed || isUnderHoverCover || PointerRest.isResting }
    var showsHover: Bool { isHovered && !isHoverSuppressed }

    // A popover opened from inside the cover mounts on the content view, above the cover rather than in it.
    private var isUnderHoverCover: Bool {
        guard let cover = (host.window as? HostWindow)?.hoverCover, !host.isDescendant(of: cover) else { return false }
        guard let shared = host.ancestorShared(with: cover),
            let hostBranch = Self.branch(of: host, under: shared),
            let coverBranch = Self.branch(of: cover, under: shared),
            let hostIndex = shared.subviews.firstIndex(of: hostBranch),
            let coverIndex = shared.subviews.firstIndex(of: coverBranch)
        else { return true }
        return hostIndex < coverIndex
    }

    private static func branch(of view: NSView, under ancestor: NSView) -> NSView? {
        var view = view
        while let parent = view.superview {
            if parent === ancestor { return view }
            view = parent
        }
        return nil
    }

    init(host: NSView, hoverChanged: @escaping () -> Void, focusChanged: @escaping () -> Void) {
        self.host = host
        self.hoverChanged = hoverChanged
        self.focusChanged = focusChanged
    }

    // A control that moves out from under a still pointer never gets `mouseExited`.
    func updateTrackingArea() {
        if let trackingArea { host.removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: host.bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
            owner: host)
        host.addTrackingArea(area)
        trackingArea = area
        if hoverFollowsPointer, host.window?.isKeyWindow == true, !host.pointerIsInside { setHovered(false) }
    }

    func pointerEntered() {
        _ = PointerRest.claimPointerMove()
        hoverFollowsPointer = true
        setHovered(true)
    }

    // A pointer that rests inside a control ends its rest without leaving it, so no `mouseEntered` says so.
    func pointerMoved() { _ = PointerRest.claimPointerMove() }

    func pointerExited() { setHovered(false) }

    func refreshHover() {
        hoverFollowsPointer = true
        setHovered(host.pointerIsInside)
    }

    // A hidden control never gets `mouseExited`, so it would come back hovered.
    func clearHover() { setHovered(false) }

    func setHovered(_ on: Bool) {
        if !on { hoverFollowsPointer = false }
        guard on != isHovered else { return }
        isHovered = on
        hoverChanged()
    }

    func setHoverSuppressed(_ suppressed: Bool) {
        guard suppressed != isOwnerSuppressed else { return }
        isOwnerSuppressed = suppressed
        if !suppressed { refreshHover() }
        hoverChanged()
    }

    func hoverCoverDidChange() {
        if !isHoverSuppressed { refreshHover() }
        hoverChanged()
    }

    func pointerRestDidChange() { hoverChanged() }

    func setKeyboardFocus(_ on: Bool) {
        guard on != hasKeyboardFocus else { return }
        hasKeyboardFocus = on
        focusChanged()
    }

    func easeFill(_ color: NSColor, from start: CGColor? = nil) {
        guard let layer = host.layer else { return }
        let target = color.cgColor
        guard start != nil || layer.backgroundColor != target else { return }
        Motion.ease(layer, keyPath: "backgroundColor", to: target, from: start)
    }

    func snapFill(_ color: NSColor) {
        guard let layer = host.layer else { return }
        layer.removeAnimation(forKey: "motion.backgroundColor")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = color.cgColor
        CATransaction.commit()
    }

    // On an accent fill a neutral edge vanishes, so the ring turns `onAccent` and steps inside the edge.
    func showFocusRing(_ shown: Bool, onAccent: Bool = false) {
        let chrome = Theme.current.chrome
        host.layer?.borderWidth = ChromeMetrics.Border.width
        host.layer?.borderColor = (shown && !onAccent ? chrome.focusRing : .clear).cgColor
        guard onAccent || accentRing != nil, let ring = accentRing ?? makeAccentRing() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.borderColor = (shown && onAccent ? chrome.onAccent.nsColor : .clear).cgColor
        CATransaction.commit()
    }

    func layoutFocusRing() {
        guard let ring = accentRing, let layer = host.layer else { return }
        let width = ChromeMetrics.Border.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = host.bounds.insetBy(dx: width, dy: width)
        ring.cornerRadius = max(0, layer.cornerRadius - width)
        CATransaction.commit()
    }

    var accentRingForTesting: CALayer? { accentRing }

    private func makeAccentRing() -> CALayer? {
        guard let layer = host.layer else { return nil }
        let ring = CALayer()
        ring.borderWidth = ChromeMetrics.Border.width
        ring.borderColor = NSColor.clear.cgColor
        layer.addSublayer(ring)
        accentRing = ring
        layoutFocusRing()
        return ring
    }
}
