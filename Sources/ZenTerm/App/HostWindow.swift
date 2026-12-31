import AppKit
import ZenTermCore

final class HostWindow: NSWindow {
    static let minimumContentSize = NSSize(width: 480, height: 320)
    static let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]

    var contentWidth: CGFloat { contentRect(forFrameRect: frame).width }

    private lazy var chromeFieldEditor = ChromeTextView.makeFieldEditor()

    // Measured from the window's top-left corner: the close button's leading edge and the buttons' vertical center.
    struct WindowButtonPlacement: Equatable {
        let leading: CGFloat
        let centerFromTop: CGFloat

        func shifted(by dx: CGFloat) -> WindowButtonPlacement {
            WindowButtonPlacement(leading: leading + dx, centerFromTop: centerFromTop)
        }
    }

    private struct WindowButtonLayout {
        let titlebarHeight: CGFloat
        let origins: [NSWindow.ButtonType: NSPoint]
    }

    static let windowButtonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    private var windowButtonPlacement: WindowButtonPlacement?
    private var windowButtonsVisible = true
    private var windowButtonMove = 0
    static let slideKey = "windowButton.slide"
    static let fadeKey = "windowButton.fade"
    // Captured before the first placement, since AppKit exposes no default to return the buttons to.
    private var defaultWindowButtonLayout: WindowButtonLayout?

    var hoverCover: NSView? {
        didSet {
            guard hoverCover !== oldValue else { return }
            if hoverCover != nil {
                paneFlights.cancel()
                RowMenu.closeCovered(in: self)
            }
            for host in contentView?.descendants(ofType: (any HoverSuppressing).self) ?? [] {
                host.hoverCoverDidChange()
            }
        }
    }

    var floatCoversPanes = false {
        didSet {
            guard floatCoversPanes != oldValue else { return }
            for host in contentView?.descendants(ofType: PanelHostView.self) ?? [] {
                host.floatCoverDidChange(floatCoversPanes)
            }
        }
    }

    /// Sets `contentMinSize` because a mounted overlay otherwise collapses the size AppKit derives from constraints.
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: Self.styleMask,
            backing: .buffered,
            defer: false
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        contentMinSize = Self.minimumContentSize
        tabbingMode = .disallowed
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        setWindowButtonsHidden(!GeneralConfig.current.showsWindowButtons)
        for name in [
            NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
            NSWindow.didDeminiaturizeNotification,
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(titlebarWasLaidOut), name: name, object: self)
        }
        for name in [
            NSWindow.didResizeNotification, NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification,
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(settlePaneFlights), name: name, object: self)
        }
    }

    @objc private func settlePaneFlights() { paneFlights.cancel() }

    // The frame size the active tab's panes need at their floors, given the current frame size.
    var paneFloorSize: (NSSize) -> NSSize? = { _ in nil }

    func sizeKeepingPaneFloors(_ proposed: NSSize) -> NSSize {
        Self.size(proposed, keepingPaneFloors: paneFloorSize(frame.size), from: frame.size)
    }

    // A resize drag stops where a pane meets its floor, and never grows a window whose panes are already squeezed.
    static func size(_ proposed: NSSize, keepingPaneFloors floor: NSSize?, from current: NSSize) -> NSSize {
        guard let floor else { return proposed }
        return NSSize(
            width: max(proposed.width, min(floor.width, current.width)),
            height: max(proposed.height, min(floor.height, current.height)))
    }

    func setFrameWithinLimits(_ frame: NSRect, animate: Bool) {
        let panes = paneFloorSize(self.frame.size) ?? .zero
        setFrame(Self.frameWithinLimits(frame, for: self, minimumSize: panes), display: true, animate: animate)
    }

    // A saved frame can sit under the minimum or off the display.
    static func frameWithinLimits(_ frame: NSRect, for window: NSWindow, minimumSize: NSSize) -> NSRect {
        var target = frame
        let floor = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        target.size.width = max(target.width, floor.width, minimumSize.width)
        target.size.height = max(target.height, floor.height, minimumSize.height)
        if let visible = (Self.screen(holdingMostOf: frame) ?? NSScreen.main ?? window.screen)?.visibleFrame {
            target.size.width = min(target.width, visible.width)
            target.size.height = min(target.height, visible.height)
            target.origin.x = min(max(target.minX, visible.minX), visible.maxX - target.width)
            target.origin.y = min(max(target.minY, visible.minY), visible.maxY - target.height)
        }
        return target
    }

    private static func screen(holdingMostOf frame: NSRect) -> NSScreen? {
        let overlaps = NSScreen.screens.map { ($0, $0.frame.intersection(frame)) }.filter { !$0.1.isNull }
        return overlaps.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    // AppKit lays the titlebar out again on these, and on a hide or an alpha change, putting the buttons back.
    @objc private func titlebarWasLaidOut() {
        if windowButtonPlacement != nil { layoutWindowButtons() }
    }

    override var title: String {
        didSet { titlebarWasLaidOut() }
    }

    var fileDrop: FileDrop? {
        didSet { if fileDrop != nil { registerForDraggedTypes([.fileURL]) } }
    }

    var onPress: (() -> Void)?
    private weak var container: NSView?
    private var cursorTrail: CursorTrailTracker?
    let paneFlights = PaneFlights()
    private var paneFlightInput = PaneFlightInput()

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let took = super.makeFirstResponder(responder)
        if took { cursorTrail?.focusChanged() }
        return took
    }

    func mount(_ container: NSView) {
        guard let contentView else { fatalError("HostWindow has no content view") }
        contentView.addSubview(container)
        self.container = container
        applyCursorTrail()
        NotificationCenter.default.addObserver(
            self, selector: #selector(configChanged), name: .configDidChange, object: nil)
    }

    @objc private func configChanged(_ note: Notification) {
        if ConfigChange.from(note).contains(.cursorTrail) { applyCursorTrail() }
    }

    private func applyCursorTrail() {
        guard GeneralConfig.current.cursorTrail else {
            cursorTrail?.remove()
            cursorTrail = nil
            return
        }
        guard cursorTrail == nil, let contentView, let container else { return }
        cursorTrail = CursorTrailTracker(window: self, content: contentView, above: container)
    }

    override func sendEvent(_ event: NSEvent) {
        guard !paneFlightInput.blocks(event, settle: { paneFlights.settlePointer(at: event.locationInWindow) })
        else { return }
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown: onPress?()
        default: break
        }
        super.sendEvent(event)
    }

    // A menu shortcut such as Paste comes here and never through `sendEvent`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown { onPress?() }
        return super.performKeyEquivalent(with: event)
    }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        guard object is NSTextField else { return super.fieldEditor(createFlag, for: object) }
        return chromeFieldEditor
    }

    func moveWindowButtons(to placement: WindowButtonPlacement, visible: Bool, animated: Bool) {
        if defaultWindowButtonLayout == nil { defaultWindowButtonLayout = currentWindowButtonLayout() }
        let before = windowButtons.map(onScreenOrigin)
        for button in windowButtons {
            for key in [Self.slideKey, Self.fadeKey] { button.layer?.removeAnimation(forKey: key) }
        }
        let wasShown = windowButtons.contains { !$0.isHidden && $0.alphaValue > 0 }
        windowButtonPlacement = placement
        windowButtonsVisible = visible
        windowButtonMove &+= 1
        let move = windowButtonMove
        let shown = visible && GeneralConfig.current.showsWindowButtons
        let opacity: CGFloat = shown ? 1 : 0
        if shown { setWindowButtonsHidden(false) }
        guard animated, !Motion.isReduceMotionEnabled() else {
            for windowButton in windowButtons { windowButton.alphaValue = opacity }
            if !shown { setWindowButtonsHidden(true) }
            layoutWindowButtons()
            return
        }
        for windowButton in windowButtons { windowButton.alphaValue = opacity }
        layoutWindowButtons(keepingTitlebarHeight: true)
        CATransaction.begin()
        CATransaction.setCompletionBlock(
            Motion.landing { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.windowButtonMove == move else { return }
                    if !shown { self.setWindowButtonsHidden(true) }
                    self.layoutWindowButtons()
                }
            })
        for (button, start) in zip(windowButtons, before) {
            slide(button, from: start, fade: shown == wasShown ? nil : shown)
        }
        CATransaction.commit()
    }

    // A layer animation: the buttons' own frame setter answers to AppKit's titlebar layout, not to an animator.
    private func slide(_ button: NSButton, from start: NSPoint, fade fadingIn: Bool?) {
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        let end = button.convert(button.bounds, to: nil).origin
        let move = CABasicAnimation(keyPath: "transform.translation")
        move.fromValue = NSValue(size: NSSize(width: start.x - end.x, height: start.y - end.y))
        move.toValue = NSValue(size: .zero)
        move.duration = Motion.pageSlideDuration
        move.timingFunction = Motion.landingTiming
        layer.add(move, forKey: Self.slideKey)
        guard let fadingIn else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fadingIn ? 0 : 1
        fade.toValue = fadingIn ? 1 : 0
        fade.duration = Motion.fadeDuration
        fade.beginTime = CACurrentMediaTime() + (fadingIn ? fadeInDelay : 0)
        fade.fillMode = .backwards
        fade.timingFunction = Motion.easeOutTiming
        layer.add(fade, forKey: Self.fadeKey)
    }

    // Coming in, the fade lands with the slide, so the buttons never show before the card arrives.
    private var fadeInDelay: CFTimeInterval { Motion.pageSlideDuration - Motion.fadeDuration }

    private func onScreenOrigin(_ button: NSButton) -> NSPoint {
        let origin = button.convert(button.bounds, to: nil).origin
        let inFlight = (button.layer?.presentation()?.value(forKeyPath: "transform.translation") as? NSValue)?.sizeValue
        return NSPoint(x: origin.x + (inFlight?.width ?? 0), y: origin.y + (inFlight?.height ?? 0))
    }

    func reapplyWindowChrome() {
        guard let windowButtonPlacement else {
            return setWindowButtonsHidden(!GeneralConfig.current.showsWindowButtons)
        }
        moveWindowButtons(to: windowButtonPlacement, visible: windowButtonsVisible, animated: false)
    }

    private var windowButtons: [NSButton] { Self.windowButtonTypes.compactMap { standardWindowButton($0) } }

    var windowButtonsWidth: CGFloat {
        let frames = windowButtons.map(\.frame)
        return (frames.map(\.maxX).max() ?? 0) - (frames.map(\.minX).min() ?? 0)
    }

    private func setWindowButtonsHidden(_ hidden: Bool) {
        for windowButton in windowButtons { windowButton.isHidden = hidden }
        if windowButtonPlacement != nil { layoutWindowButtons() }
    }

    private var coveredViews: [any TitlebarCovered]?
    private var titlebarCovers: [TitlebarStillView] = []

    func titlebarCoveredViewsChanged() { coveredViews = nil }

    // AppKit calls this after every event, so a cover is in place before the next press.
    override func update() {
        super.update()
        coverTitlebarViews()
    }

    private func coverTitlebarViews() {
        guard let titlebarContainer else { return }
        let views = coveredViews ?? contentView?.descendants(ofType: (any TitlebarCovered).self) ?? []
        coveredViews = views
        let band = titlebarContainer.bounds
        let covered = views.filter { !$0.isHiddenOrHasHiddenAncestor }
            .map { titlebarContainer.convert($0.titlebarCoveredRect, from: $0).intersection(band) }
            .filter { !$0.isEmpty }
        while titlebarCovers.count > covered.count { titlebarCovers.removeLast().removeFromSuperview() }
        while titlebarCovers.count < covered.count { titlebarCovers.append(TitlebarStillView()) }
        for (cover, frame) in zip(titlebarCovers, covered) {
            if cover.superview !== titlebarContainer { titlebarContainer.addSubview(cover) }
            if cover.frame != frame { cover.frame = frame }
        }
    }

    private var titlebarContainer: NSView? { standardWindowButton(.closeButton)?.superview?.superview }

    private func currentWindowButtonLayout() -> WindowButtonLayout? {
        guard let titlebarContainer else { return nil }
        var origins: [NSWindow.ButtonType: NSPoint] = [:]
        for type in Self.windowButtonTypes { origins[type] = standardWindowButton(type)?.frame.origin }
        return WindowButtonLayout(titlebarHeight: titlebarContainer.frame.height, origins: origins)
    }

    // Mid-slide the titlebar keeps its height, so a button leaving a taller one is not clipped on the way out.
    private func layoutWindowButtons(keepingTitlebarHeight: Bool = false) {
        guard let layout = defaultWindowButtonLayout, let placement = windowButtonPlacement, let titlebarContainer,
            let closeOrigin = layout.origins[.closeButton],
            let buttonHeight = standardWindowButton(.closeButton)?.frame.height
        else { return }
        let height = max(
            layout.titlebarHeight, placement.centerFromTop + buttonHeight / 2,
            keepingTitlebarHeight ? titlebarContainer.frame.height : 0)
        titlebarContainer.frame = NSRect(
            x: titlebarContainer.frame.minX, y: frame.height - height, width: titlebarContainer.frame.width,
            height: height)
        for type in Self.windowButtonTypes {
            guard let origin = layout.origins[type], let button = standardWindowButton(type) else { continue }
            button.setFrameOrigin(
                NSPoint(
                    x: placement.leading + origin.x - closeOrigin.x,
                    y: height - placement.centerFromTop - buttonHeight / 2))
        }
    }
}

extension HostWindow: NSDraggingDestination {
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { fileDrop?.operation(for: sender) ?? [] }
    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { fileDrop?.operation(for: sender) ?? [] }
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool { fileDrop?.perform(sender) ?? false }
}
