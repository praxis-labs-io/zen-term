import AppKit

final class AppButton: NSButton, HoverSuppressing {
    enum Variant { case primary, secondary, muted, destructive, link, quietLink }

    // Where a link goes: further into the app, or out to the browser.
    enum Arrow {
        case within
        case outside

        var symbol: String {
            switch self {
            case .within: return "arrow.right"
            case .outside: return "arrow.up.right"
            }
        }
    }

    private static let height = ChromeMetrics.Height.control
    static let horizontalPadding = ChromeMetrics.Spacing.s8

    var onTap: () -> Void

    var isKeyboardFocusable = false
    var onArrowUp: (() -> Void)?
    var onArrowDown: (() -> Void)?
    var onArrowLeft: (() -> Void)?
    var onArrowRight: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?

    private let variant: Variant
    private let symbolName: String?
    private let arrow: Arrow?
    private var labelText: String
    private lazy var controlState = ControlState(
        host: self, hoverChanged: { [unowned self] in restyle() }, focusChanged: { [unowned self] in restyle() })
    private let insetRing = CALayer()

    override var isEnabled: Bool {
        didSet { restyle() }
    }

    // Layout lines the title up with the text around it, and the padding stays a click target outside the column.
    var alignsByTitle = false {
        didSet { invalidateIntrinsicContentSize() }
    }

    // SF Symbol baseline metadata would otherwise pad the frame past `height`.
    override var alignmentRectInsets: NSEdgeInsets {
        guard alignsByTitle, !isSymbolOnly else { return NSEdgeInsets() }
        let inset = titleInset
        return NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
    }

    override var intrinsicContentSize: NSSize {
        guard !isSymbolOnly else { return NSSize(width: Self.height, height: Self.height) }
        let width = alignsByTitle ? attributedTitle.size().width : paddedWidth
        return NSSize(width: width, height: Self.height)
    }

    // The cell's size, not `super.intrinsicContentSize`, which reads `alignmentRectInsets` and would recurse.
    private var paddedWidth: CGFloat { (cell?.cellSize.width ?? 0) + Self.horizontalPadding * 2 }

    private var titleInset: CGFloat { (paddedWidth - attributedTitle.size().width) / 2 }

    // `AppButtonCell` centers the title, so NSButton's own baseline sits above the drawn text.
    override var firstBaselineOffsetFromTop: CGFloat {
        guard let drawn = drawnBaselineFromTop else { return super.firstBaselineOffsetFromTop }
        return drawn
    }

    override var lastBaselineOffsetFromBottom: CGFloat {
        guard let drawn = drawnBaselineFromTop else { return super.lastBaselineOffsetFromBottom }
        return controlHeight - drawn
    }

    private var controlHeight: CGFloat { bounds.height > 0 ? bounds.height : Self.height }

    private var drawnBaselineFromTop: CGFloat? {
        let title = attributedTitle
        guard !isSymbolOnly, title.length > 0,
            let font = title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        else { return nil }
        return (controlHeight - title.size().height) / 2 + font.ascender
    }

    private var isSymbolOnly: Bool {
        symbolName != nil && labelText.isEmpty
    }

    init(
        title: String = "", variant: Variant, symbol: String? = nil,
        keyEquivalent: String = "", keyEquivalentModifierMask: NSEvent.ModifierFlags = [],
        arrow: Arrow? = nil, onTap: @escaping () -> Void = {}
    ) {
        precondition(arrow == nil || variant == .link || variant == .quietLink, "only a link takes an arrow")
        self.onTap = onTap
        self.variant = variant
        self.symbolName = symbol
        self.arrow = arrow
        self.labelText = title
        super.init(frame: .zero)
        let cell = AppButtonCell()
        self.cell = cell
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        insetRing.borderColor = NSColor.clear.cgColor
        insetRing.borderWidth = ChromeMetrics.Border.width
        insetRing.cornerRadius = ChromeMetrics.Radius.control - ChromeMetrics.Border.width
        layer?.addSublayer(insetRing)
        setButtonType(.momentaryChange)
        cell.imageDimsWhenDisabled = false
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.sm, weight: .semibold)
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            imagePosition = .imageOnly
        }
        target = self
        action = #selector(fire)
        self.keyEquivalent = keyEquivalent
        self.keyEquivalentModifierMask = keyEquivalentModifierMask
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setTitle(_ title: String) {
        labelText = title
        restyle()
    }

    func reapplyTheme() {
        restyle()
    }

    override var acceptsFirstResponder: Bool { isKeyboardFocusable && isEnabled }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { controlState.setKeyboardFocus(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { controlState.setKeyboardFocus(false) }
        return ok
    }

    // The focus ring is drawn on a layer border instead.
    override func drawFocusRingMask() {}

    override func keyDown(with event: NSEvent) {
        guard isKeyboardFocusable else { return super.keyDown(with: event) }
        switch KeyboardFocus.key(for: event) {
        case .up: onArrowUp?()
        case .down: onArrowDown?()
        case .left where onArrowLeft != nil: onArrowLeft?()
        case .right where onArrowRight != nil: onArrowRight?()
        case .tab(let shift):
            if shift {
                (onBacktab ?? onArrowUp)?()
            } else {
                (onTab ?? onArrowDown)?()
            }
        case .activate where variant == .destructive && !KeyboardFocus.isReturn(event): return
        case .activate: fire()
        default: super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        controlState.updateTrackingArea()
    }

    override func viewDidHide() {
        super.viewDidHide()
        controlState.clearHover()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insetRing.frame = bounds.insetBy(dx: ChromeMetrics.Border.width, dy: ChromeMetrics.Border.width)
        CATransaction.commit()
    }

    var isHoverSuppressed: Bool { controlState.isHoverSuppressed }
    func setHoverSuppressed(_ suppressed: Bool) { controlState.setHoverSuppressed(suppressed) }
    func hoverCoverDidChange() { controlState.hoverCoverDidChange() }
    func pointerRestDidChange() { controlState.pointerRestDidChange() }
    func refreshHover() { controlState.refreshHover() }

    override func mouseEntered(with event: NSEvent) { controlState.pointerEntered() }
    override func mouseMoved(with event: NSEvent) { controlState.pointerMoved() }
    override func mouseExited(with event: NSEvent) { controlState.pointerExited() }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    private func restyle() {
        let chrome = Theme.current.chrome
        let (textColor, background) = isEnabled ? enabledColors(chrome) : disabledColors(chrome)
        controlState.easeFill(background)
        let outlined = isEnabled && controlState.hasKeyboardFocus
        let insetOutlined = outlined && variant == .primary
        controlState.showFocusRing(outlined && !insetOutlined)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insetRing.borderColor = (insetOutlined ? chrome.onAccent.nsColor : .clear).cgColor
        CATransaction.commit()
        if symbolName != nil {
            contentTintColor = textColor
        } else {
            let isLink = variant == .link || variant == .quietLink
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: textColor,
                .font: isLink ? ChromeType.font(.body) : ChromeType.font(.small, weight: .semibold),
            ]
            let title = NSMutableAttributedString(string: labelText, attributes: attributes)
            if let arrow { title.append(Self.arrowText(arrow, color: textColor, attributes: attributes)) }
            attributedTitle = title
            if arrow != nil { setAccessibilityLabel(labelText) }
        }
    }

    private static func arrowText(
        _ arrow: Arrow, color: NSColor, attributes: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let config = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.xs, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard
            let image = NSImage(systemSymbolName: arrow.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        else { return NSAttributedString() }
        let attachment = NSTextAttachment()
        attachment.image = image
        let glyph = NSMutableAttributedString(string: " ", attributes: attributes)
        glyph.append(NSAttributedString(attachment: attachment))
        return glyph
    }

    private func enabledColors(_ chrome: ChromeTheme) -> (text: NSColor, background: NSColor) {
        let isHovered = controlState.showsHover
        switch variant {
        case .primary:
            return (chrome.onAccent.nsColor, isHovered ? Self.primaryHoverFill(chrome) : chrome.accent.nsColor)
        case .secondary:
            return (chrome.ink(.subtle), isHovered ? chrome.fill(.hover) : .clear)
        case .muted:
            return (chrome.ink(.subtle), chrome.fill(isHovered ? .hover : .rest))
        case .destructive:
            return (chrome.destructive.nsColor, chrome.fill(isHovered ? .hover : .rest))
        case .link:
            return (chrome.ink(isHovered ? .normal : .subtle), .clear)
        case .quietLink:
            return (chrome.ink(isHovered ? .normal : .muted), .clear)
        }
    }

    private func disabledColors(_ chrome: ChromeTheme) -> (text: NSColor, background: NSColor) {
        switch variant {
        case .primary, .muted, .destructive: return (chrome.ink(.faint), chrome.fill(.rest))
        case .secondary, .link, .quietLink: return (chrome.ink(.faint), .clear)
        }
    }

    // Away from `onAccent`: blending toward it narrows the label's contrast.
    private static func primaryHoverFill(_ chrome: ChromeTheme) -> NSColor {
        let away = chrome.onAccent == chrome.background ? chrome.foreground : chrome.background
        return ChromeTheme.surface(
            tint: chrome.tint(away, alpha: ChromeTheme.primaryHoverBlend), over: chrome.accent.nsColor)
    }

    @objc private func fire() { onTap() }

    var insetRingForTesting: CALayer { insetRing }

    #if DEBUG
        func forceFocusForGallery() { controlState.setKeyboardFocus(true) }
    #endif
}

// AppKit hands `drawTitle` a disabled title already recolored in the system color, which follows the macOS appearance, not the theme.
private final class AppButtonCell: NSButtonCell {
    override func drawTitle(_ _: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let title = attributedTitle
        let size = title.size()
        let width = min(size.width, frame.width)
        let rect = NSRect(
            x: frame.minX + (frame.width - width) / 2,
            y: frame.minY + (frame.height - size.height) / 2,
            width: width, height: size.height)
        if width < size.width {
            truncatingTail(title).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            title.draw(in: rect)
        }
        return rect
    }

    private func truncatingTail(_ title: NSAttributedString) -> NSAttributedString {
        let truncated = NSMutableAttributedString(attributedString: title)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        truncated.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: truncated.length))
        return truncated
    }
}
