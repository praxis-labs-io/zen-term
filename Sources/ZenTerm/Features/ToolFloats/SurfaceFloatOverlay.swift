import AppKit
import TerminalKit

class SurfaceFloatOverlay: NSView, TerminalModeHost, ThemeReapplying {
    private let onDismiss: () -> Void
    private let content: NSView
    private let contentInset: CGFloat
    /// Not `CardView`, so the hosted terminal receives `mouseDown`.
    private let card = ShadowCardView()
    private let ring = RingFillView()
    private let elevation = OutsideShadowView(tier: .float)
    private let blur = NSVisualEffectView()
    private var dismiss = DismissGate()
    let header: PaneHeader?
    var cardView: NSView { card }

    // Lazy only so its callback can capture self: `init` builds it, since it pins the content and mounts the header.
    private lazy var chrome = ModeChrome(
        container: card, content: content, padding: contentInset, header: header,
        onStripsChanged: { [weak self] in self?.stripsMoved() })

    var backgroundOverride: TerminalColor? {
        didSet {
            guard oldValue != backgroundOverride else { return }
            applyBackground()
        }
    }

    var paintedBackgroundForTesting: (fill: CGColor?, ring: NSColor) {
        (card.layer?.backgroundColor, ring.color)
    }

    init(
        content: NSView,
        widthFraction: CGFloat,
        heightFraction: CGFloat,
        contentInset: CGFloat,
        cornerRadius: CGFloat,
        header: PaneHeader? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.onDismiss = onDismiss
        self.header = header
        self.content = content
        self.contentInset = contentInset
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let backdrop = BackdropView(onClick: onDismiss)
        backdrop.wantsLayer = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)

        CardChrome.applyTerminalHost(to: card, cornerRadius: cornerRadius)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        elevation.outset = FloatShadow.Tier.float.reach
        elevation.cornerRadius = cornerRadius
        elevation.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(elevation)

        blur.material = .hudWindow
        blur.blendingMode = .withinWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = cornerRadius
        blur.layer?.masksToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(blur)

        ring.cornerRadius = cornerRadius
        ring.contentView = content
        ring.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(ring)

        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        content.setContentHuggingPriority(.defaultLow, for: .vertical)
        card.addSubview(content)

        let w = card.widthAnchor.constraint(equalTo: widthAnchor, multiplier: widthFraction)
        w.priority = .defaultHigh
        let h = card.heightAnchor.constraint(equalTo: heightAnchor, multiplier: heightFraction)
        h.priority = .defaultHigh
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            w, h,
            elevation.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: -FloatShadow.Tier.float.reach),
            elevation.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: FloatShadow.Tier.float.reach),
            elevation.topAnchor.constraint(equalTo: card.topAnchor, constant: -FloatShadow.Tier.float.reach),
            elevation.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: FloatShadow.Tier.float.reach),
            blur.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            blur.topAnchor.constraint(equalTo: card.topAnchor),
            blur.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ring.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ring.topAnchor.constraint(equalTo: card.topAnchor),
            ring.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: contentInset),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -contentInset),
        ])

        chrome.applyHeaderShown()
        applyBackground()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Marks the ring for redisplay: `content` is not yet positioned while its ancestor lays out.
    override func layout() {
        super.layout()
        ring.needsDisplay = true
    }

    private func applyBackground() {
        let background = (backgroundOverride ?? Theme.current.chrome.background).nsColor
        let isSolid = GeneralConfig.current.terminalBehavior.isBackgroundSolid
        card.layer?.backgroundColor = isSolid ? background.cgColor : nil
        ring.isHidden = isSolid
        blur.isHidden = isSolid
        ring.color = Theme.current.chrome.translucentBackground(over: backgroundOverride)
        chrome.linkVeilColor = background
    }

    var borderForTesting: (color: CGColor?, width: CGFloat) {
        (card.layer?.borderColor, card.layer?.borderWidth ?? -1)
    }

    func reapplyTheme() {
        CardChrome.reapplyEdge(to: card)
        elevation.reapplyTheme()
        applyBackground()
    }

    func reapplyTerminalBehavior() { applyBackground() }

    func applyHeaderShown() { chrome.applyHeaderShown() }

    func setScrollCursor(
        _ state: ScrollCursorView.State?, readout: String?, metrics: @escaping () -> TerminalCellMetrics?
    ) {
        chrome.setScrollCursor(state, readout: readout, metrics: metrics)
    }

    @discardableResult
    func setFindFieldShown(_ shown: Bool) -> FindField? { chrome.setFindFieldShown(shown) }

    private func stripsMoved() {
        applyBackground()
        ring.needsDisplay = true
    }

    var findFieldForTesting: FindField? { chrome.findFieldForTesting }
    var scrollCursorForTesting: ScrollCursorView { chrome.scrollCursorForTesting }
    var shownHeaderForTesting: PaneHeader? { chrome.shownHeaderForTesting }

    func animateIn() {
        superview?.layoutSubtreeIfNeeded()
        Motion.springScaleFade(card, appearing: true)
    }

    func animateOut(completion: @escaping () -> Void) {
        guard dismiss.begin() else { return }
        Motion.springScaleFade(card, appearing: false, completion: completion)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        dismiss.isDismissing ? nil : super.hitTest(point)
    }

}

extension SurfaceFloatOverlay {
    convenience init(card: ToolFloat, content: NSView, header: PaneHeader, onDismiss: @escaping () -> Void) {
        self.init(
            content: content, widthFraction: card.widthFraction, heightFraction: card.heightFraction,
            contentInset: ChromeMetrics.Spacing.s10, cornerRadius: ChromeMetrics.Radius.surface, header: header,
            onDismiss: onDismiss)
    }

    // Lays a card out rather than computing it: the card's edges round to the backing scale, which moves a row.
    static func contentSize(of card: ToolFloat, presentedBy present: (SurfaceFloatOverlay) -> Void) -> NSSize {
        let placeholder = NSView()
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "", path: nil), controls: [], onControl: { _ in })
        let overlay = SurfaceFloatOverlay(card: card, content: placeholder, header: header) {}
        present(overlay)
        overlay.superview?.layoutSubtreeIfNeeded()
        defer { overlay.removeFromSuperview() }
        return placeholder.frame.size
    }
}
