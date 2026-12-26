import AppKit

// The closed face of a picker: the control that opens its card, its focus and fill, and the keys that reach it while closed.
class PickerAnchor: ControlView {
    enum Style {
        case field
        // No box or chevron: the State ladder's fills on a mono caption, for a picker that reads as a label at rest.
        case plain
    }

    var onArrowUp: (() -> Void)?
    var onArrowDown: (() -> Void)?
    var onArrowLeft: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?

    let style: Style
    private let chevron = NSImageView()
    private let maxListWidth: CGFloat?
    private(set) lazy var popover: ListPopover = {
        let popover = ListPopover(anchor: self, anchorToggles: true, fitsRowsUpTo: maxListWidth)
        popover.onSelfClose = { [weak self] in self?.listDidSelfClose() }
        popover.absorbsEscape = { [weak self] in self?.absorbsEscape() ?? false }
        return popover
    }()

    var isPopoverOpen: Bool { popover.isOpen }

    var contentTrailingAnchor: NSLayoutXAxisAnchor { style == .field ? chevron.leadingAnchor : trailingAnchor }

    init(style: Style, maxListWidth: CGFloat? = nil) {
        self.style = style
        self.maxListWidth = maxListWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        switch style {
        case .field:
            chevron.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)
            chevron.symbolConfiguration = .init(pointSize: ChromeMetrics.Icon.xs, weight: .semibold)
            chevron.contentTintColor = Theme.current.chrome.ink(.muted)
            chevron.translatesAutoresizingMaskIntoConstraints = false
            addSubview(chevron)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
                chevron.trailingAnchor.constraint(
                    equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset),
                chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        case .plain:
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.sm).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func openList() {}

    func closeList() {
        popover.close()
        restyle()
    }

    func listDidSelfClose() { restyle() }

    func absorbsEscape() -> Bool { false }

    func listKeyDown(_ key: KeyboardFocus.Key?) {}

    func reapplyTheme() {
        restyle()
        chevron.contentTintColor = Theme.current.chrome.ink(.muted)
    }

    func restyle() {
        switch style {
        case .field:
            FieldChrome.apply(to: self, isFocused: hasKeyboardFocus || popover.isOpen)
        case .plain:
            let chrome = Theme.current.chrome
            easeFill(popover.isOpen ? chrome.fill(.active) : showsHover ? chrome.fill(.hover) : .clear)
        }
    }

    #if DEBUG
        func forceFocusForGallery() { setKeyboardFocus(true) }
    #endif

    override var acceptsFirstResponder: Bool { true }
    override func drawFocusRingMask() {}
    override func hoverDidChange() { restyle() }
    override func focusDidChange() { restyle() }

    /// The open card lives on the window's content view, so it would outlive a torn-out ancestor.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { closeList() }
    }

    override func keyDown(with event: NSEvent) {
        let key = KeyboardFocus.key(for: event)
        if key == .activate, event.isARepeat { return }
        guard !popover.isOpen else { return listKeyDown(key) }
        switch key {
        case .activate: openList()
        case .up: onArrowUp?()
        case .down: onArrowDown?()
        case .left where onArrowLeft != nil: onArrowLeft?()
        case .tab(let shift) where onTab != nil || onBacktab != nil: shift ? onBacktab?() : onTab?()
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !takesSecondaryClick(event) else { return }
        window?.makeFirstResponder(self)
        popover.isOpen ? closeList() : openList()
    }

    /// The anchor's labels and glyphs are controls that would swallow the click, so the whole view takes it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }
}

extension PickerAnchor: ThemeReapplying {}
