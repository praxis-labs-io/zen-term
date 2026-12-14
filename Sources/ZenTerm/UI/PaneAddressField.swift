import AppKit

// A pane header's path slot. In a web pane it is a field: a fill around the address, its glyph and its badge.
final class PaneAddressField: ControlView {
    let text: FocusReportingField
    private let glyph = GlyphView()
    private let badge = NSTextField(labelWithString: "")
    private let chevron = GlyphView()
    private lazy var textLeading = text.leadingAnchor.constraint(equalTo: leadingAnchor)
    private lazy var textAfterGlyph = text.leadingAnchor.constraint(
        equalTo: glyph.trailingAnchor, constant: ChromeMetrics.Spacing.s4)
    private lazy var hugsText = text.trailingAnchor.constraint(equalTo: trailingAnchor)
    private lazy var fieldEnd = text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
    private lazy var fillsField: NSLayoutConstraint = {
        let fill = text.trailingAnchor.constraint(equalTo: trailingAnchor)
        fill.priority = .defaultLow - 1
        return fill
    }()
    // An editable field has no intrinsic width, so at rest this holds it to its text and the badge follows the text.
    private lazy var restWidth = text.widthAnchor.constraint(lessThanOrEqualToConstant: 0)
    private lazy var badgeAfterText = badge.leadingAnchor.constraint(
        equalTo: text.trailingAnchor, constant: ChromeMetrics.Spacing.s6)
    private lazy var badgeEnd = badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
    private var laidOutWidth: CGFloat = 0

    var onResize: (() -> Void)?
    // A click in a field already being edited asks for its list, since focus no longer opens it.
    var onListRequest: (() -> Void)?

    var isField = false {
        didSet {
            guard isField != oldValue else { return }
            applyInsets()
            applyChrome(animated: false)
        }
    }

    var isEditing = false {
        didSet {
            guard isEditing != oldValue else { return }
            applyInsets()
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

    // The glyphs center half the x-height of `font` above the text's baseline, since its frame centers its line box.
    init(text: FocusReportingField, font: NSFont) {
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
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.xs, weight: .medium)
        chevron.isHidden = true
        [glyph, text, badge, chevron].forEach(addSubview)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xs),
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.s6),
            glyph.centerYAnchor.constraint(equalTo: text.firstBaselineAnchor, constant: -font.xHeight / 2),
            badge.firstBaselineAnchor.constraint(equalTo: text.firstBaselineAnchor),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s6),
            chevron.centerYAnchor.constraint(equalTo: text.firstBaselineAnchor, constant: -font.xHeight / 2),
        ])
        applyInsets()
        applyChrome(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var showsBadge: Bool { isField && !isEditing && badgeWord != nil }
    private var leadingRoom: CGFloat {
        guard isField else { return 0 }
        guard !glyph.isHidden else { return ChromeMetrics.Spacing.s6 }
        return ChromeMetrics.Spacing.s6 + glyph.intrinsicContentSize.width + ChromeMetrics.Spacing.s4
    }

    private var trailingRoom: CGFloat {
        guard isField else { return 0 }
        return ChromeMetrics.Spacing.s6 + chevron.intrinsicContentSize.width + ChromeMetrics.Spacing.s4
    }

    private var badgeRoom: CGFloat {
        showsBadge ? badge.intrinsicContentSize.width + ChromeMetrics.Spacing.s6 : 0
    }

    // The width the text can take beside the glyph, badge and chevron, whatever width its text holds it to now.
    var textRoom: CGFloat { textRoom(within: bounds.width) }

    func textRoom(within width: CGFloat) -> CGFloat { max(0, width - leadingRoom - trailingRoom - badgeRoom) }

    func width(showing textWidth: CGFloat) -> CGFloat { leadingRoom + textWidth + badgeRoom + trailingRoom }

    func textDidChange() {
        restWidth.constant = ceil(text.cell?.cellSize.width ?? 0)
    }

    override func layout() {
        super.layout()
        guard bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        onResize?()
    }

    // A click anywhere in the field edits the address, not only on its text.
    override func mouseDown(with event: NSEvent) {
        guard isField, text.isEditable else { return super.mouseDown(with: event) }
        guard text.currentEditor() == nil else {
            onListRequest?()
            return
        }
        window?.makeFirstResponder(text)
    }

    override func resetCursorRects() {
        guard isField else { return }
        let (chevronSide, textSide) = bounds.divided(atDistance: trailingRoom, from: .maxXEdge)
        addCursorRect(textSide, cursor: .iBeam)
        addCursorRect(chevronSide, cursor: .arrow)
    }

    override func hoverDidChange() { applyChrome(animated: true) }

    func reapplyTheme() { applyChrome(animated: false) }

    private func applyInsets() {
        textLeading.constant = isField ? ChromeMetrics.Spacing.s6 : 0
        for end in [fieldEnd, fillsField, badgeEnd] { end.constant = -trailingRoom }
        chevron.isHidden = !isField
        let hasGlyph = isField && !glyph.isHidden
        badge.isHidden = !showsBadge
        let wanted: [(NSLayoutConstraint, Bool)] = [
            (textAfterGlyph, hasGlyph), (textLeading, !hasGlyph), (hugsText, !isField), (fieldEnd, isField),
            (fillsField, isField), (restWidth, isField && !isEditing), (badgeAfterText, showsBadge),
            (badgeEnd, showsBadge),
        ]
        NSLayoutConstraint.deactivate(wanted.filter { !$0.1 }.map(\.0))
        NSLayoutConstraint.activate(wanted.filter { $0.1 }.map(\.0))
        window?.invalidateCursorRects(for: self)
    }

    private func applyChrome(animated: Bool) {
        let chrome = Theme.current.chrome
        glyph.contentTintColor = chrome.ink(.subtle)
        badge.textColor = chrome.ink(.muted)
        chevron.contentTintColor = chrome.ink(.subtle)
        guard isField else {
            snapFill(.clear)
            layer?.borderColor = NSColor.clear.cgColor
            return
        }
        let fill = chrome.fill(showsHover && !isEditing ? .hover : .rest)
        if animated { easeFill(fill) } else { snapFill(fill) }
        showFocusRing(isEditing)
    }
}
