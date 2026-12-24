import AppKit

final class ShowcaseAction: NSButton, HoverSuppressing, ThemeReapplying {
    typealias Size = ChromeMetrics.ShowcaseAction
    private let size: Size
    private let focusesOnClick: Bool
    private let softensLightGradient: Bool
    private var isTakingKeyboardFocus = false
    var onFocusChanged: () -> Void = {}
    private let onTap: () -> Void
    private let base = CALayer()
    private let face = CALayer()
    private let ring = CALayer()
    private var lastState: ShowcaseActionSkin.State?
    private lazy var controlState = ControlState(
        host: self, hoverChanged: { [weak self] in self?.needsDisplay = true },
        focusChanged: { [weak self] in
            self?.updateFocus()
            self?.onFocusChanged()
        })

    init(
        _ title: String, size: Size, focusesOnClick: Bool = true, softensLightGradient: Bool = false,
        onTap: @escaping () -> Void
    ) {
        self.softensLightGradient = softensLightGradient
        self.size = size
        self.focusesOnClick = focusesOnClick
        self.onTap = onTap
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layer?.addSublayer(base)
        layer?.addSublayer(face)
        ring.borderColor = NSColor.clear.cgColor
        ring.borderWidth = ChromeMetrics.Border.paneFocus
        face.addSublayer(ring)
        target = self
        action = #selector(activate)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Setting a title restores AppKit's text layer above the moving face.
    override var title: String {
        didSet {
            imagePosition = .imageOnly
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(label.size().width) + size.padding * 2, height: size.height)
    }

    private var label: NSAttributedString {
        let font = ChromeType.Showcase.action(size)
        let chrome = Theme.current.chrome
        let ink = isEnabled ? ChromeThemeDeriver.showcaseInk(chrome).nsColor : chrome.ink(.faint)
        return NSAttributedString(
            string: title,
            attributes: [
                .font: font, .kern: font.pointSize * ChromeType.Showcase.actionTracking, .foregroundColor: ink,
            ])
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard !bounds.isEmpty else { return }
        let state: ShowcaseActionSkin.State =
            isEnabled && isHighlighted ? .press : isEnabled && controlState.showsHover ? .hover : .rest
        let skin = ShowcaseActionSkin(size: size, state: state, softensLightGradient: softensLightGradient)
        let animated = lastState != nil && lastState != state && face.bounds.size == bounds.size
        lastState = state
        let scale = window?.backingScaleFactor ?? layer?.contentsScale ?? 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        base.frame = bounds.insetBy(dx: -Size.glowReach, dy: -Size.glowReach)
        face.bounds = bounds
        let inset = ChromeMetrics.Spacing.s6 + ring.borderWidth
        ring.frame = bounds.insetBy(dx: -inset, dy: -inset)
        ring.cornerRadius = size.radius + inset
        updateFocus()
        let center = NSPoint(x: bounds.midX, y: bounds.midY + (isFlipped ? -state.lift : state.lift))
        if animated {
            let duration = state == .press ? Motion.Showcase.actionPress : Motion.Showcase.actionLift
            Motion.ease(face, keyPath: "position.y", to: center.y, duration: duration)
            Motion.crossfade(base, duration: state == .press ? duration : Motion.Showcase.actionGlow)
        } else {
            if face.position.x != center.x { Motion.cancel(face, keyPath: "position.y") }
            face.position = center
        }
        let text = label
        paint(base, scale: scale) { skin.base(in: $0) }
        paint(face, scale: scale) { skin.face(in: $0, label: text) }
    }

    private func paint(_ layer: CALayer, scale: CGFloat, draw: @escaping (NSRect) -> Void) {
        let image = NSImage(size: layer.bounds.size, flipped: false) { rect in
            draw(rect)
            return true
        }
        layer.contentsScale = scale
        layer.contents = image.layerContents(forContentsScale: scale)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    @objc private func activate() { onTap() }

    // AppKit promotes any clicked view that accepts, so one off the work's path accepts only in `takeKeyboardFocus`.
    override var acceptsFirstResponder: Bool { isEnabled && (focusesOnClick || isTakingKeyboardFocus) }

    func takeKeyboardFocus() {
        isTakingKeyboardFocus = true
        window?.makeFirstResponder(self)
        isTakingKeyboardFocus = false
        showKeyboardFocus()
    }

    override func drawFocusRingMask() {}

    override func keyDown(with event: NSEvent) {
        if KeyboardFocus.isReturn(event) || KeyboardFocus.isSpace(event) {
            if !event.isARepeat && isEnabled { activate() }
        } else {
            super.keyDown(with: event)
        }
    }

    // Return works on the default action without a ring. Tab also reaches an already focused default.
    func showKeyboardFocus() { controlState.setKeyboardFocus(true) }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { controlState.setKeyboardFocus(false) }
        return accepted
    }

    private func updateFocus() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.borderColor = ChromeThemeDeriver.showcaseInk(Theme.current.chrome).nsColor.cgColor
        ring.isHidden = !isEnabled || !controlState.hasKeyboardFocus
        CATransaction.commit()
    }

    func reapplyTheme() { needsDisplay = true }

    override func viewDidHide() {
        super.viewDidHide()
        controlState.clearHover()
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
