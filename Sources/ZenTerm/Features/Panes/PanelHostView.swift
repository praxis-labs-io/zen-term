import AppKit
import TerminalKit
import ZenTermCore

final class PanelHostView: NSView, TerminalModeHost, ThemeReapplying {
    private let onFocusRequest: () -> Void
    private let pane = NSView()
    private let clip = NSView()
    private let content: NSView
    // Square: `pane` and `clip` round it between them.
    private let ring = RingFillView()
    // A sibling above `clip`, not inside it: a mode strip mounts into `clip` later and would land above it.
    private let veil = PaneVeilView()
    private let edge = CardOutlineView()
    let header: PaneHeader?
    // Content that isn't a terminal paints no background of its own, so a translucent panel fills it whole.
    private let fillsContent: Bool

    // Lazy only so its callback can capture self: `init` builds it, since it pins the content and mounts the header.
    private lazy var chrome = ModeChrome(
        container: clip, content: content, padding: padding, header: header,
        onStripsChanged: { [weak self] in self?.stripsMoved() })

    var isFocused: Bool = false { didSet { if oldValue != isFocused { updateBorder() } } }

    var isZoomed: Bool = false { didSet { header?.isZoomed = isZoomed } }

    var onSizeChange: (() -> Void)?
    var onThemeChange: (() -> Void)?
    private var laidOutSize: NSSize = .zero

    func setScrollCursor(
        _ state: ScrollCursorView.State?, readout: String?, metrics: @escaping () -> TerminalCellMetrics?
    ) {
        chrome.setScrollCursor(state, readout: readout, metrics: metrics)
    }

    @discardableResult
    func setFindFieldShown(_ shown: Bool) -> FindField? { chrome.setFindFieldShown(shown) }

    /// Background first: below alpha 1 that unhides the ring, and a hidden view drops a redisplay request.
    private func stripsMoved() {
        applyBackground()
        ring.needsDisplay = true
    }

    private let padding: CGFloat

    init(
        content: NSView, header: PaneHeader? = nil, fillsContent: Bool = false,
        edgeToEdge: Bool = false, onFocusRequest: @escaping () -> Void
    ) {
        padding = edgeToEdge ? 0 : ChromeMetrics.Spacing.s10
        self.onFocusRequest = onFocusRequest
        self.fillsContent = fillsContent
        self.content = content
        self.header = header
        super.init(frame: .zero)

        wantsLayer = true
        pane.wantsLayer = true
        pane.layer?.masksToBounds = true
        addSubview(pane)

        content.translatesAutoresizingMaskIntoConstraints = false
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(clip)
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.contentView = content
        clip.addSubview(ring)
        clip.addSubview(content)
        veil.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(veil)
        edge.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(edge)
        chrome.applyHeaderShown()
        applyBackground()

        pane.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor),
            pane.topAnchor.constraint(equalTo: topAnchor),
            pane.bottomAnchor.constraint(equalTo: bottomAnchor),
            clip.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            clip.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            clip.topAnchor.constraint(equalTo: pane.topAnchor),
            clip.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            veil.topAnchor.constraint(equalTo: pane.topAnchor),
            veil.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            edge.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            edge.topAnchor.constraint(equalTo: pane.topAnchor),
            edge.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            ring.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            ring.topAnchor.constraint(equalTo: clip.topAnchor),
            ring.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: padding),
            content.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -padding),
        ])

        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Only marks the ring dirty: AppKit lays out top-down, so `content` is not positioned yet here.
    override func layout() {
        super.layout()
        applyCorners()
        ring.needsDisplay = true
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        onSizeChange?()
    }

    // Which corners sit in a window corner follows the pane's place in the window, not only its size.
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        needsLayout = true
    }

    // Two radii need two clipping layers: a mask over the Metal terminal would cost an offscreen pass every frame.
    private func applyCorners() {
        let corners = CardCorners.of(self)
        edge.corners = corners
        let windowCorners = corners.inWindowCorner
        let surfaceCorners = CardCorners.Mask.all.subtracting(windowCorners)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pane.layer?.cornerRadius = CardCorners.windowCornerRadius
        pane.layer?.maskedCorners = CardCorners.layerCorners(windowCorners, flipped: pane.isFlipped)
        for view in [clip, veil] as [NSView] {
            view.layer?.cornerRadius = ChromeMetrics.Radius.surface
            view.layer?.maskedCorners = CardCorners.layerCorners(surfaceCorners, flipped: view.isFlipped)
        }
        CATransaction.commit()
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        (window as? HostWindow)?.paneFlights.willDraw(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { (window as? HostWindow)?.paneFlights.cancel(containing: self) }
        super.viewWillMove(toWindow: newWindow)
        (window as? HostWindow)?.titlebarCoveredViewsChanged()
    }

    override func viewDidMoveToWindow() {
        (window as? HostWindow)?.titlebarCoveredViewsChanged()
        super.viewDidMoveToWindow()
        needsLayout = true
        veil.setRaised((window as? HostWindow)?.floatCoversPanes ?? false, animated: false)
    }

    func floatCoverDidChange(_ covered: Bool) { veil.setRaised(covered, animated: true) }

    var isVeiledForTesting: Bool { veil.isRaised }

    var backgroundOverride: TerminalColor? {
        didSet {
            guard oldValue != backgroundOverride else { return }
            applyBackground()
        }
    }

    var shownHeaderForTesting: PaneHeader? { chrome.shownHeaderForTesting }

    var isHitTransparent = false
    // The card's own plain views would let a press on its padding move the window, since AppKit asks the hit view.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHitTransparent, let hit = super.hitTest(point) else { return nil }
        return hit === pane || hit === clip || hit === ring ? self : hit
    }

    // A press on a pane's padding focuses the pane. Beside a header a near miss would otherwise move the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onFocusRequest()
        super.mouseDown(with: event)
    }

    private static var idleBorder: NSColor { Theme.current.chrome.fill(alpha: ChromeTheme.hairline) }

    func reapplyTheme() {
        applyBackground()
        updateBorder()
        onThemeChange?()
    }

    func reapplyTerminalBehavior() { applyBackground() }

    func reapplyChromeLayout() {
        needsLayout = true
        chrome.applyHeaderShown()
    }

    /// Translucent, the clip stops filling, or it repaints the terminal background behind a see-through surface.
    private func applyBackground() {
        let background = (backgroundOverride ?? Theme.current.chrome.background).nsColor
        let isSolid = GeneralConfig.current.terminalBehavior.isBackgroundSolid
        let translucent = Theme.current.chrome.translucentBackground(over: backgroundOverride)
        clip.layer?.backgroundColor = isSolid ? background.cgColor : (fillsContent ? translucent.cgColor : nil)
        ring.isHidden = isSolid || fillsContent
        ring.color = translucent
        veil.color = background
        chrome.linkVeilColor = background
    }

    private func updateBorder() {
        edge.edge = isFocused ? Theme.current.chrome.accent.nsColor : Self.idleBorder
        edge.edgeWidth = isFocused ? ChromeMetrics.Border.paneFocus : ChromeMetrics.Border.width
    }
}
