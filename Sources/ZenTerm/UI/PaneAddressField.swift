import AppKit

// A pane header's path slot. In a page it is a clickable read-only pill around the address, its glyph and its badge.
final class PaneAddressField: ControlView {
    let text: NSTextField
    private let glyph = GlyphView()
    private let badge = NSTextField(labelWithString: "")
    private lazy var textLeading = text.leadingAnchor.constraint(equalTo: leadingAnchor)
    private lazy var textAfterGlyph = text.leadingAnchor.constraint(
        equalTo: glyph.trailingAnchor, constant: ChromeMetrics.Spacing.s4)
    private lazy var hugsText = text.trailingAnchor.constraint(equalTo: trailingAnchor)
    private lazy var fieldEnd = text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
    private lazy var badgeAfterText = badge.leadingAnchor.constraint(
        equalTo: text.trailingAnchor, constant: ChromeMetrics.Spacing.s6)
    private lazy var badgeEnd = badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
    private var laidOutWidth: CGFloat = 0

    var onResize: (() -> Void)?
    var onOpenPicker: (() -> Void)?

    var isField = false {
        didSet {
            guard isField != oldValue else { return }
            applyInsets()
            applyChrome(animated: false)
        }
    }

    var isPickerOpen = false {
        didSet {
            guard isPickerOpen != oldValue else { return }
            applyChrome(animated: false)
        }
    }

    var glyphSymbol: String? {
        didSet {
            guard glyphSymbol != oldValue else { return }
            glyph.image = glyphSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            glyph.isHidden = glyphSymbol == nil
            applyInsets()
        }
    }

    var badgeWord: String? {
        didSet {
            guard badgeWord != oldValue else { return }
            badge.stringValue = badgeWord ?? ""
            applyInsets()
        }
    }

    // The glyph centers half the x-height of `font` above the text's baseline, since its frame centers its line box.
    init(text: NSTextField, font: NSFont) {
        self.text = text
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.xs, weight: .medium)
        glyph.isHidden = true
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        glyph.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = ChromeType.font(.caption)
        badge.isHidden = true
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        [glyph, text, badge].forEach(addSubview)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xs),
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.s6),
            glyph.centerYAnchor.constraint(equalTo: text.firstBaselineAnchor, constant: -font.xHeight / 2),
            badge.firstBaselineAnchor.constraint(equalTo: text.firstBaselineAnchor),
        ])
        applyInsets()
        applyChrome(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var showsBadge: Bool { isField && badgeWord != nil }
    private var leadingRoom: CGFloat {
        guard isField else { return 0 }
        guard !glyph.isHidden else { return ChromeMetrics.Spacing.s6 }
        return ChromeMetrics.Spacing.s6 + glyph.intrinsicContentSize.width + ChromeMetrics.Spacing.s4
    }

    private var trailingRoom: CGFloat { isField ? ChromeMetrics.Spacing.s6 : 0 }

    private var badgeRoom: CGFloat {
        showsBadge ? badge.intrinsicContentSize.width + ChromeMetrics.Spacing.s6 : 0
    }

    var textRoom: CGFloat { max(0, bounds.width - leadingRoom - trailingRoom - badgeRoom) }

    func width(showing textWidth: CGFloat) -> CGFloat { leadingRoom + textWidth + badgeRoom + trailingRoom }

    override var acceptsFirstResponder: Bool { isField }

    override func drawFocusRingMask() {}

    override func layout() {
        super.layout()
        guard bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        onResize?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isField else { return super.hitTest(point) }
        guard !isHidden, alphaValue > 0 else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard !takesSecondaryClick(event) else { return }
        guard isField else { return super.mouseDown(with: event) }
        onOpenPicker?()
    }

    override func keyDown(with event: NSEvent) {
        guard isField, KeyboardFocus.key(for: event) == .activate else { return super.keyDown(with: event) }
        if !event.isARepeat { onOpenPicker?() }
    }

    override func resetCursorRects() {
        guard isField else { return }
        addCursorRect(bounds, cursor: .arrow)
    }

    override func isAccessibilityElement() -> Bool { isField }

    override func accessibilityRole() -> NSAccessibility.Role? { isField ? .button : super.accessibilityRole() }

    override func accessibilityLabel() -> String? { isField ? "Address" : super.accessibilityLabel() }

    override func accessibilityValue() -> Any? { isField ? text.stringValue : super.accessibilityValue() }

    override func accessibilityPerformPress() -> Bool {
        guard isField else { return false }
        onOpenPicker?()
        return true
    }

    override func hoverDidChange() { applyChrome(animated: true) }

    override func focusDidChange() { applyChrome(animated: false) }

    func reapplyTheme() { applyChrome(animated: false) }

    private func applyInsets() {
        textLeading.constant = isField ? ChromeMetrics.Spacing.s6 : 0
        fieldEnd.constant = -trailingRoom
        badgeEnd.constant = -trailingRoom
        let hasGlyph = isField && !glyph.isHidden
        badge.isHidden = !showsBadge
        let wanted: [(NSLayoutConstraint, Bool)] = [
            (textAfterGlyph, hasGlyph), (textLeading, !hasGlyph), (hugsText, !isField), (fieldEnd, isField),
            (badgeAfterText, showsBadge), (badgeEnd, showsBadge),
        ]
        NSLayoutConstraint.deactivate(wanted.filter { !$0.1 }.map(\.0))
        NSLayoutConstraint.activate(wanted.filter { $0.1 }.map(\.0))
        window?.invalidateCursorRects(for: self)
    }

    private func applyChrome(animated: Bool) {
        let chrome = Theme.current.chrome
        glyph.contentTintColor = chrome.ink(.subtle)
        badge.textColor = chrome.ink(.muted)
        guard isField else {
            snapFill(.clear)
            layer?.borderColor = NSColor.clear.cgColor
            return
        }
        let fill = chrome.fill(isPickerOpen ? .active : showsHover ? .hover : .rest)
        if animated { easeFill(fill) } else { snapFill(fill) }
        showFocusRing(isPickerOpen || hasKeyboardFocus)
    }
}
