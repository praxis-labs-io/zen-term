import AppKit

// The sidebar footer's Keep Awake control: a cup at rest, the held glyph and what ends the hold while it is on.
final class KeepAwakeIndicator: ControlView, ThemeReapplying {
    struct Content: Equatable {
        var isOn = false
        var keepsDisplayOn = false
        var detail: String?
        var isBatteryLow = false
    }

    static let cupSymbol = "cup.and.saucer"
    private static let displaySymbol = "display"
    private static let side = ChromeMetrics.Height.sm
    private static let cupImage = IconCatalog.image(cupSymbol, pointSize: ChromeMetrics.Icon.sm)
    private static let displayImage = IconCatalog.image(displaySymbol, pointSize: ChromeMetrics.Icon.sm)
    // Centres the cup in the off-state square, so it stays put when the label appears.
    private static let leadingInset = (side - (cupImage?.size.width ?? 0)) / 2
    private static let trailingInset = ChromeMetrics.Spacing.s8
    private static let gap = ChromeMetrics.Spacing.s6

    var onClick: () -> Void
    var isActive = false { didSet { restyle() } }
    private(set) var content = Content()

    private let glyph = GlyphView()
    private let awakeLabel = NSTextField(labelWithString: "Awake")
    private let detailLabel = NSTextField(labelWithString: "")
    private let stack = NSStackView()
    private let tooltip = TooltipHost(label: "Keep Awake")
    private lazy var offConstraints = [
        widthAnchor.constraint(equalToConstant: Self.side),
        stack.centerXAnchor.constraint(equalTo: centerXAnchor),
    ]
    private lazy var onConstraints = [
        stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadingInset),
        stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
    ]

    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        translatesAutoresizingMaskIntoConstraints = false

        glyph.imageScaling = .scaleNone
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        awakeLabel.font = ChromeType.font(.caption, weight: .medium)
        detailLabel.font = ChromeType.font(.caption, face: .digits)
        for label in [awakeLabel, detailLabel] {
            label.lineBreakMode = .byClipping
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [glyph, awakeLabel, detailLabel] { stack.addArrangedSubview(view) }
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.side),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Keep Awake")
        render(content, force: true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ content: Content) { render(content, force: false) }

    func reapplyTheme() { restyle() }

    override func hoverDidChange() {
        if !showsHover { tooltip.hide(from: self) }
        restyle()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isHoverSuppressed else { return }
        tooltip.show(from: self)
    }

    override func mouseDown(with event: NSEvent) {
        tooltip.hide(from: self)
        onClick()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }

    override func accessibilityValue() -> Any? {
        guard content.isOn else { return "Off" }
        let parts = [
            content.keepsDisplayOn ? "display on" : nil, content.detail, content.isBatteryLow ? "battery low" : nil,
        ]
        return (["Awake"] + parts.compactMap { $0 })
            .joined(separator: ", ")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { tooltip.hide(from: self) }
    }

    var glyphTintForTesting: NSColor? { glyph.contentTintColor }
    var showsDisplayForTesting: Bool { glyph.image != nil && glyph.image === Self.displayImage }
    var glyphFrameForTesting: NSRect { glyph.convert(glyph.bounds, to: nil) }
    var tooltipLabelForTesting: String { tooltip.label }
    var awakeTextForTesting: String? { awakeLabel.isHidden ? nil : awakeLabel.stringValue }
    var detailTextForTesting: String? { detailLabel.isHidden ? nil : detailLabel.stringValue }

    #if DEBUG
        func forceHoverForGallery() { setHovered(true) }
    #endif

    private func render(_ content: Content, force: Bool) {
        guard force || content != self.content else { return }
        self.content = content
        let showsDisplay = content.isOn && content.keepsDisplayOn
        glyph.image = showsDisplay ? Self.displayImage : Self.cupImage
        awakeLabel.isHidden = !content.isOn
        detailLabel.stringValue = content.detail ?? ""
        detailLabel.isHidden = !content.isOn || content.detail == nil
        NSLayoutConstraint.deactivate(content.isOn ? offConstraints : onConstraints)
        NSLayoutConstraint.activate(content.isOn ? onConstraints : offConstraints)
        relabelTooltip(Self.tooltipLabel(for: content))
        restyle()
    }

    private func relabelTooltip(_ label: String) {
        guard label != tooltip.label else { return }
        tooltip.label = label
        window?.contentView?.layoutSubtreeIfNeeded()
        tooltip.relabel(from: self)
    }

    private static func tooltipLabel(for content: Content) -> String {
        guard content.isOn else { return "Keep Awake" }
        return content.keepsDisplayOn ? "Keep Awake: Mac and display" : "Keep Awake: This Mac"
    }

    private func restyle() {
        let chrome = Theme.current.chrome
        let fill: NSColor
        if isActive {
            fill = chrome.fill(.active)
        } else if showsHover {
            fill = chrome.fill(.hover)
        } else {
            fill = .clear
        }
        easeFill(fill)
        let ink = chrome.ink(showsHover || isActive ? .normal : .subtle)
        let held = content.isBatteryLow ? chrome.warning.nsColor : chrome.accent.nsColor
        glyph.contentTintColor = content.isOn ? held : ink
        awakeLabel.textColor = ink
        detailLabel.textColor = chrome.ink(.muted)
    }
}
