import AppKit

final class ChromeScroller: NSScroller, ThemeReapplying, HoverSuppressing {
    enum KnobState {
        case rest
        case pointerInLane
        case dragging
    }

    private lazy var controlState = ControlState(
        host: self, hoverChanged: { [weak self] in self?.needsDisplay = true }, focusChanged: {})
    private var isDragging = false {
        didSet { needsDisplay = true }
    }

    var knobState: KnobState {
        if isDragging { return .dragging }
        return controlState.showsHover ? .pointerInLane : .rest
    }

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style)
        -> CGFloat
    {
        ChromeMetrics.Scroller.lane
    }

    // "Show scroll bars: Always", or Automatic with a mouse attached, would otherwise bring back the legacy track.
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    var knobColor: NSColor {
        let chrome = Theme.current.chrome
        switch knobState {
        case .rest: return chrome.fill(alpha: ChromeTheme.divider)
        case .pointerInLane: return chrome.ink(.faint)
        case .dragging: return chrome.ink(.muted)
        }
    }

    var knobPath: NSBezierPath? {
        let track = rect(for: .knob)
        guard !track.isEmpty else { return nil }
        let vertical = bounds.height >= bounds.width
        let thickness = knobState == .rest ? ChromeMetrics.Scroller.knob : ChromeMetrics.Scroller.knobEngaged
        let endInset = ChromeMetrics.Scroller.endInset
        let knob =
            vertical
            ? NSRect(
                x: bounds.midX - thickness / 2, y: track.minY + endInset,
                width: thickness, height: max(thickness, track.height - 2 * endInset))
            : NSRect(
                x: track.minX + endInset, y: bounds.midY - thickness / 2,
                width: max(thickness, track.width - 2 * endInset), height: thickness)
        let radius = ChromeMetrics.Radius.capsule(thickness)
        return NSBezierPath(roundedRect: knob, xRadius: radius, yRadius: radius)
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        guard let knobPath else { return }
        knobColor.setFill()
        knobPath.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        controlState.updateTrackingArea()
    }

    override func viewDidHide() {
        super.viewDidHide()
        controlState.clearHover()
    }

    // AppKit's overlay reveal keeps tracking areas of its own here, so an exit from one is not the pointer leaving.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        followPointer(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        followPointer(event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        controlState.pointerMoved()
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = testPart(event.locationInWindow) == .knob
        super.mouseDown(with: event)
        isDragging = false
        controlState.refreshHover()
    }

    var isHoverSuppressed: Bool { controlState.isHoverSuppressed }
    func setHoverSuppressed(_ suppressed: Bool) { controlState.setHoverSuppressed(suppressed) }
    func hoverCoverDidChange() { controlState.hoverCoverDidChange() }
    func pointerRestDidChange() { controlState.pointerRestDidChange() }
    func refreshHover() { controlState.refreshHover() }

    private func followPointer(_ event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            controlState.pointerEntered()
        } else {
            controlState.pointerExited()
        }
    }

    func reapplyTheme() { needsDisplay = true }
}
