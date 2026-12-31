import AppKit
import TerminalKit
import ZenTermCore

class SurfaceFloatOverlay: NSView, TerminalModeHost, ThemeReapplying {
    private let onDismiss: () -> Void
    private let content: NSView
    private let contentInset: CGFloat
    private let card = CardView()
    private let backdrop: BackdropView
    private let cardArea = NSLayoutGuide()
    private var areaPins: [NSLayoutConstraint] = []
    private let ring = RingFillView()
    private let elevation: OutsideShadowView
    private let blur = NSVisualEffectView()
    private var dismiss = DismissGate()
    private var usesWindowFlight = false
    var onThemeChange: (() -> Void)?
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

    init(
        content: NSView,
        widthFraction: CGFloat,
        heightFraction: CGFloat,
        contentInset: CGFloat,
        cornerRadius: CGFloat,
        header: PaneHeader? = nil,
        fillsContent: Bool = false,
        isolatesLightShadow: Bool = false,
        onDismiss: @escaping () -> Void
    ) {
        elevation = OutsideShadowView(tier: .float, isolatesLightShadow: isolatesLightShadow)
        self.onDismiss = onDismiss
        self.backdrop = BackdropView(onClick: onDismiss)
        self.header = header
        self.content = content
        self.contentInset = contentInset
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        addLayoutGuide(cardArea)
        pinArea(leadingAnchor, trailingAnchor, topAnchor, bottomAnchor)
        backdrop.wantsLayer = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)

        CardChrome.applyTerminalHost(to: card, cornerRadius: cornerRadius)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        elevation.cornerRadius = cornerRadius
        elevation.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(elevation)
        elevation.surround(card)

        blur.material = .hudWindow
        blur.blendingMode = .withinWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = cornerRadius
        blur.layer?.masksToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(blur)

        ring.cornerRadius = cornerRadius
        ring.contentView = fillsContent ? nil : content
        ring.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(ring)

        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        content.setContentHuggingPriority(.defaultLow, for: .vertical)
        card.addSubview(content)

        let w = card.widthAnchor.constraint(equalTo: cardArea.widthAnchor, multiplier: widthFraction)
        w.priority = .defaultHigh
        let h = card.heightAnchor.constraint(equalTo: cardArea.heightAnchor, multiplier: heightFraction)
        h.priority = .defaultHigh
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: cardArea.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: cardArea.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: cardArea.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: cardArea.bottomAnchor),
            card.centerXAnchor.constraint(equalTo: cardArea.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: cardArea.centerYAnchor),
            w, h,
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

    func reapplyTheme() {
        CardChrome.reapplyEdge(to: card)
        elevation.reapplyTheme()
        elevation.surround(card)
        applyBackground()
        onThemeChange?()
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

    var shownHeaderForTesting: PaneHeader? { chrome.shownHeaderForTesting }

    func animateIn() {
        superview?.layoutSubtreeIfNeeded()
        Motion.springScaleFade(card, appearing: true)
    }

    var holdsKeyboard: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    func animateOut(completion: @escaping () -> Void) {
        guard dismiss.begin() else { return }
        let resuming = Motion.FloatFlight.springResume(on: card)
        Motion.springScaleFade(card, appearing: false, resuming: resuming, completion: completion)
    }

    func mount(in root: NSView, above floor: NSView, covering area: NSLayoutGuide) {
        let topFloat = root.subviews.last { $0 is SurfaceFloatOverlay }
        root.addSubview(self, positioned: .above, relativeTo: topFloat ?? floor)
        pinArea(area.leadingAnchor, area.trailingAnchor, area.topAnchor, area.bottomAnchor)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: root.leadingAnchor),
            trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topAnchor.constraint(equalTo: root.topAnchor),
            bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }

    private func pinArea(
        _ leading: NSLayoutXAxisAnchor, _ trailing: NSLayoutXAxisAnchor,
        _ top: NSLayoutYAxisAnchor, _ bottom: NSLayoutYAxisAnchor
    ) {
        NSLayoutConstraint.deactivate(areaPins)
        areaPins = [
            cardArea.leadingAnchor.constraint(equalTo: leading),
            cardArea.trailingAnchor.constraint(equalTo: trailing),
            cardArea.topAnchor.constraint(equalTo: top),
            cardArea.bottomAnchor.constraint(equalTo: bottom),
        ]
        NSLayoutConstraint.activate(areaPins)
    }

    var flightPose: Motion.FloatFlight.Pose? { Motion.FloatFlight.presentation(of: card) }

    func flyIn(from home: FloatHome?, swapping: Bool, resuming: Motion.FloatFlight.Pose?) {
        usesWindowFlight = true
        superview?.layoutSubtreeIfNeeded()
        Motion.floatFlight(card, home: home?.rect(in: window), phase: swapping ? .swapIn : .show, resuming: resuming)
    }

    func flyOut(to home: FloatHome?, swapping: Bool, completion: @escaping () -> Void) {
        guard dismiss.begin() else { return }
        superview?.layoutSubtreeIfNeeded()
        let target = swapping ? nil : home?.rect(in: window)
        let transfer = (window as? HostWindow)?.paneFlights.takePose(of: card)
        Motion.floatFlight(
            card, home: target, phase: swapping ? .swapOut : .hide,
            resuming: transfer.map { Motion.FloatFlight.Pose(frame: $0, opacity: 1) }, completion: completion)
    }

    override func accessibilityChildren() -> [Any]? {
        dismiss.isDismissing ? [] : super.accessibilityChildren()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard !dismiss.isDismissing, cardArea.frame.contains(local) else { return nil }
        if usesWindowFlight, Motion.FloatFlight.isRunning(on: card) {
            let visible = Motion.FloatFlight.presentation(of: card)?.frame
            return visible?.contains(convert(local, to: nil)) == true ? card : backdrop
        }
        return super.hitTest(point)
    }
}

extension SurfaceFloatOverlay {
    convenience init(
        card: ToolFloat, content: NSView, header: PaneHeader, fillsContent: Bool = false,
        isolatesLightShadow: Bool = false, onDismiss: @escaping () -> Void
    ) {
        self.init(
            content: content, widthFraction: card.widthFraction, heightFraction: card.heightFraction,
            contentInset: ChromeMetrics.Spacing.s10, cornerRadius: ChromeMetrics.Radius.surface, header: header,
            fillsContent: fillsContent, isolatesLightShadow: isolatesLightShadow, onDismiss: onDismiss)
    }

    convenience init(
        card: ToolFloat, surface: TerminalSurface, headerContent: PaneHeader.Content, controls: [PaneHeader.Control],
        showsNotices: Bool, onControl: @escaping (PaneHeader.Control) -> Void, onDismiss: @escaping () -> Void
    ) {
        let header = PaneHeader(content: headerContent, controls: controls) { control in
            if control.isDecidedByWindow { onControl(control) } else { onDismiss() }
        }
        if showsNotices { header.showNotices(of: surface) }
        self.init(card: card, content: surface.view, header: header, onDismiss: onDismiss)
        backgroundOverride = surface.backgroundOverride
    }

}
