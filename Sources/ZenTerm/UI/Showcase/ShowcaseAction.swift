import AppKit

final class ShowcaseAction: NSButton, HoverSuppressing, ThemeReapplying {
    private typealias Space = ChromeMetrics.Spacing
    private static let radius = ChromeMetrics.Radius.surface
    private let onTap: () -> Void
    private lazy var controlState = ControlState(
        host: self, hoverChanged: { [weak self] in self?.needsDisplay = true },
        focusChanged: { [weak self] in self?.updateFocus() })

    init(_ title: String, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        self.title = title
        font = ChromeType.Showcase.action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        target = self
        action = #selector(activate)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(label.size().width) + Space.s24 * 2, height: ChromeMetrics.Height.xl)
    }

    private var label: NSAttributedString {
        NSAttributedString(
            string: title,
            attributes: [
                .font: ChromeType.Showcase.action,
                .foregroundColor: Theme.current.chrome.ink(isEnabled ? .normal : .faint),
            ])
    }

    override func draw(_ dirtyRect: NSRect) {
        let chrome = Theme.current.chrome
        let pressed = isEnabled && isHighlighted
        let hovered = isEnabled && controlState.showsHover
        let depth = pressed ? ChromeMetrics.Border.width : hovered ? Space.s4 : Space.s2
        let base = bounds.insetBy(dx: ChromeMetrics.Border.width, dy: Space.s4)
        let face = base.offsetBy(dx: 0, dy: isFlipped ? -depth : depth)
        let lip = NSBezierPath(roundedRect: base, xRadius: Self.radius, yRadius: Self.radius)
        chrome.fill(.active).setFill()
        lip.fill()
        let path = NSBezierPath(roundedRect: face, xRadius: Self.radius, yRadius: Self.radius)
        let tint = chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint)
        let surface = ChromeTheme.surface(tint: tint, over: chrome.background.nsColor)
        let light = ChromeTheme.surface(tint: chrome.fill(hovered ? .hover : .rest), over: surface)
        NSGradient(starting: light, ending: surface)?.draw(in: path, angle: isFlipped ? 90 : -90)
        chrome.fill(alpha: ChromeTheme.border).setStroke()
        path.lineWidth = ChromeMetrics.Border.width
        path.stroke()
        let text = label
        let size = text.size()
        text.draw(at: NSPoint(x: face.midX - size.width / 2, y: face.midY - size.height / 2))
    }

    @objc private func activate() { onTap() }

    override var acceptsFirstResponder: Bool { isEnabled }
    override func drawFocusRingMask() {}

    override func keyDown(with event: NSEvent) {
        if KeyboardFocus.isReturn(event) || KeyboardFocus.isSpace(event) {
            if !event.isARepeat && isEnabled { activate() }
        } else {
            super.keyDown(with: event)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { controlState.setKeyboardFocus(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { controlState.setKeyboardFocus(false) }
        return accepted
    }

    private func updateFocus() { controlState.showFocusRing(isEnabled && controlState.hasKeyboardFocus) }

    func reapplyTheme() {
        needsDisplay = true
        updateFocus()
    }

    override func layout() {
        super.layout()
        controlState.layoutFocusRing()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        controlState.updateTrackingArea()
    }

    var isHoverSuppressed: Bool { controlState.isHoverSuppressed }
    func setHoverSuppressed(_ suppressed: Bool) { controlState.setHoverSuppressed(suppressed) }
    func hoverCoverDidChange() { controlState.hoverCoverDidChange() }
    func refreshHover() { controlState.refreshHover() }
    func pointerRestDidChange() { controlState.pointerRestDidChange() }
    override func mouseEntered(with event: NSEvent) { controlState.pointerEntered() }
    override func mouseMoved(with event: NSEvent) { controlState.pointerMoved() }
    override func mouseExited(with event: NSEvent) { controlState.pointerExited() }
}
