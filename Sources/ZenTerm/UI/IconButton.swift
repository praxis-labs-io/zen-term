import AppKit

final class IconButton: ControlView, ThemeReapplying {
    var onClick: () -> Void
    private let icon = GlyphView()
    private let restingImage: NSImage?
    var actionImage: NSImage? {
        didSet {
            icon.wantsLayer = actionImage != nil
            update()
        }
    }
    private var visibleLabel: NSTextField?

    func replaceGlyph(with spinner: NSView?) {
        icon.isHidden = spinner != nil
        guard let spinner else { return }
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
        ])
    }

    var firesOnRelease = false
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var isPressed = false

    var isKeyboardFocusable = false
    var focusesOnClick = true
    var onFocusChange: ((Bool) -> Void)?
    var onArrowUp: (() -> Void)?
    var onArrowDown: (() -> Void)?
    var onArrowLeft: (() -> Void)?
    var onArrowRight: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?

    var isActive = false { didSet { update() } }

    // How an active button shows it: a fill behind its glyph, or the glyph in the accent like the Keep Awake cup.
    enum ActiveLook {
        case fill, accent
    }

    var activeLook = ActiveLook.fill { didSet { update() } }

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            setAccessibilityEnabled(isEnabled)
            window?.invalidateCursorRects(for: self)
            update()
        }
    }

    enum Activity {
        case live, warning, blocked, done

        var dotState: StateDot.State {
            switch self {
            case .live: return .live
            case .warning: return .warning
            case .blocked: return .blocked
            case .done: return .done
            }
        }
    }

    var activity: Activity? { didSet { activityDot.state = activity?.dotState } }

    var activityDotForTesting: StateDot { activityDot }
    private let activityDot = StateDot()
    private static let dotInset: CGFloat = StateDot.diameter / 2 + ChromeMetrics.Spacing.s4

    private let tooltip: TooltipHost

    private let restsFilled: Bool
    private let restInk: ChromeTheme.InkLevel

    init(
        symbol: String, size: NSSize = NSSize(width: ChromeMetrics.Height.sm, height: ChromeMetrics.Height.sm),
        pointSize: CGFloat = ChromeMetrics.Icon.sm, weight: NSFont.Weight = .medium,
        accessibilityLabel label: String, shortcut: (() -> String?)? = nil, visibleTitle: String? = nil,
        restsFilled: Bool = false, restInk: ChromeTheme.InkLevel = .subtle,
        onClick: @escaping () -> Void
    ) {
        restingImage = IconCatalog.image(symbol, pointSize: pointSize, weight: weight)
        self.onClick = onClick
        self.restsFilled = restsFilled
        self.restInk = restInk
        tooltip = TooltipHost(label: label, shortcut: shortcut)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        let image = restingImage
        icon.image = image
        icon.imageScaling = .scaleNone
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        translatesAutoresizingMaskIntoConstraints = false

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)

        activityDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(activityDot)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size.width),
            heightAnchor.constraint(equalToConstant: size.height),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(
                equalTo: centerYAnchor, constant: visibleTitle == nil ? 0 : -ChromeMetrics.Spacing.s8),
            icon.widthAnchor.constraint(equalToConstant: image?.size.width ?? 0),
            icon.heightAnchor.constraint(equalToConstant: image?.size.height ?? 0),
            activityDot.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -Self.dotInset),
            activityDot.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.dotInset),
        ])
        if let visibleTitle {
            let text = NSTextField(labelWithString: visibleTitle)
            text.font = ChromeType.font(.small)
            text.alignment = .center
            text.lineBreakMode = .byTruncatingTail
            text.maximumNumberOfLines = 1
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.setAccessibilityElement(false)
            text.translatesAutoresizingMaskIntoConstraints = false
            addSubview(text)
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.s4),
                text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s4),
                text.centerYAnchor.constraint(equalTo: centerYAnchor, constant: ChromeMetrics.Spacing.s10),
            ])
            visibleLabel = text
        }
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hoverDidChange() {
        if !showsHover { tooltip.hide(from: self) }
        update()
    }

    override func focusDidChange() {
        update()
        onFocusChange?(hasKeyboardFocus)
    }

    override func pointerDidArrive() { tooltip.show(from: self) }

    func setLabel(_ label: String) {
        guard label != tooltip.label else { return }
        tooltip.label = label
        tooltip.relabel(from: self)
        setAccessibilityLabel(label)
    }

    override func mouseDown(with event: NSEvent) {
        guard !takesSecondaryClick(event) else { return }
        tooltip.dismiss()
        guard isEnabled else { return }
        onPress?()
        guard firesOnRelease else { return onClick() }
        isPressed = event.clickCount == 1
    }
    override func mouseUp(with event: NSEvent) {
        onRelease?()
        guard isEnabled else { return }
        guard firesOnRelease, isPressed else { return super.mouseUp(with: event) }
        isPressed = false
        guard !isHiddenOrHasHiddenAncestor, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick()
    }
    override func resetCursorRects() {
        guard isEnabled else { return }
        addCursorRect(bounds, cursor: .pointingHand)
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick()
        return true
    }

    override var acceptsFirstResponder: Bool { acceptsFocus(during: NSApp?.currentEvent?.type) }

    func acceptsFocus(during event: NSEvent.EventType?) -> Bool {
        isKeyboardFocusable && (focusesOnClick || event != .leftMouseDown)
    }

    // The focus ring is drawn on a layer border instead.
    override func drawFocusRingMask() {}

    override func keyDown(with event: NSEvent) {
        guard isKeyboardFocusable else { return super.keyDown(with: event) }
        switch KeyboardFocus.key(for: event) {
        case .activate where KeyboardFocus.isUnmodified(event): if isEnabled && !event.isARepeat { onClick() }
        case .up where onArrowUp != nil: onArrowUp?()
        case .down where onArrowDown != nil: onArrowDown?()
        case .left where onArrowLeft != nil: onArrowLeft?()
        case .right where onArrowRight != nil: onArrowRight?()
        case .tab(shift: false) where onTab != nil: onTab?()
        case .tab(shift: true) where onBacktab != nil: onBacktab?()
        default: super.keyDown(with: event)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { tooltip.hide(from: self) }
    }

    var tooltipLabelForTesting: String { tooltip.label }

    func reapplyTheme() { update() }

    #if DEBUG
        func forceHoverForGallery() { setHovered(true) }
    #endif

    private func update() {
        let chrome = Theme.current.chrome
        let bg: NSColor
        let tint: NSColor
        if !isEnabled {
            bg = restsFilled ? chrome.fill(.rest) : .clear
            tint = chrome.ink(.faint)
        } else if isActive, activeLook == .accent {
            bg = showsHover ? chrome.fill(.hover) : restsFilled ? chrome.fill(.rest) : .clear
            tint = chrome.accent.nsColor
        } else if isActive {
            bg = chrome.fill(.active)
            tint = chrome.ink(.normal)
        } else if showsHover {
            bg = chrome.fill(.hover)
            tint = chrome.ink(.normal)
        } else {
            bg = restsFilled ? chrome.fill(.rest) : .clear
            tint = chrome.ink(restInk)
        }
        easeFill(bg)
        showFocusRing(hasKeyboardFocus)
        icon.contentTintColor = tint
        if let actionImage {
            let next = isEnabled && (showsHover || hasKeyboardFocus) ? actionImage : restingImage
            if icon.image !== next {
                if let layer = icon.layer, window != nil { Motion.crossfade(layer) }
                icon.image = next
            }
        }
        visibleLabel?.textColor = tint
    }
}
