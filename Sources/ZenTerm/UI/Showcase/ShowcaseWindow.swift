import AppKit

// Its own responder chain keeps samples out of the host window's panes and menu targets.
final class ShowcaseWindow: NSWindow {
    struct Composition {
        let content: NSView
        var scrolls = false
        var controls: NSView?
        var leadingFocusStops: (() -> [NSView])?
        var focusStops: [NSView] = []
        var orderedFocusStops: () -> [NSView] {
            { [leadingFocusStops, focusStops] in (leadingFocusStops?() ?? []) + focusStops }
        }
        var initialFocus: NSView?
        var landing = BrandLanding()
        // It keeps its superview until it removes itself, since moving a Metal layer can block its next drawable.
        var departing: NSView?
    }

    private static let presentationSize = NSSize(width: 1040, height: 768)
    private weak var returnWindow: NSWindow?
    weak var fallbackWindow: NSWindow?
    private let clock: MainClock
    private let stage = NSView()
    private var controls: NSView?
    private var bottom: NSLayoutConstraint?
    private var pins: [NSLayoutConstraint] = []
    private var lifetime: ShowcaseLifetime?
    private(set) var isDismissing = false
    // A button can replace the composition during dispatch. Don't carry that input into a later presentation.
    private var dispatchingKeyDown = false
    private var focusStops: () -> [NSView] = { [] }
    private lazy var editor = ChromeTextView.makeFieldEditor()
    var onWillDismiss: ((ShowcaseWindow) -> Void)?
    var onDismiss: (() -> Void)?

    init(title: String, returningTo source: NSWindow?, openingFrame: NSRect? = nil, clock: MainClock = TimerClock()) {
        returnWindow = source
        self.clock = clock
        let size = Self.presentationSize
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        let preferred = source?.frame ?? openingFrame
        if preferred == nil { center() }
        setFrame(HostWindow.frameWithinLimits(preferred ?? frame, for: self, minimumSize: size), display: false)
        updateMinimumSize()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateMinimumSize), name: NSWindow.didChangeScreenNotification, object: self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateMinimumSize), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        let root = NSView()
        root.wantsLayer = true
        contentView = root
        stage.wantsLayer = true
        stage.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stage)
        NSLayoutConstraint.activate([
            stage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stage.topAnchor.constraint(equalTo: root.topAnchor),
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshTheme), name: .configDidChange, object: nil)
        refreshTheme()
    }

    @objc private func updateMinimumSize() {
        let size = Self.presentationSize
        let available = (screen ?? NSScreen.main)?.visibleFrame.size ?? size
        contentMinSize = NSSize(width: min(size.width, available.width), height: min(size.height, available.height))
    }

    @objc private func refreshTheme() {
        backgroundColor = Theme.current.chrome.background.nsColor
        contentView?.reapplyThemeTree()
    }

    func present(_ build: (ShowcaseLifetime) -> Composition) {
        guard !isDismissing, let root = contentView else { return }
        let replacing = lifetime != nil
        lifetime?.cancel()
        let visit = ShowcaseLifetime(clock: clock)
        lifetime = visit
        let composition = build(visit)
        makeFirstResponder(nil)
        if let departing = composition.departing {
            NSLayoutConstraint.deactivate(pins)
            NSLayoutConstraint.activate(edges(of: departing, on: root))
        } else if replacing, let layer = stage.layer {
            Motion.crossfade(layer, duration: Motion.Showcase.departure)
        }
        for view in stage.subviews where view !== composition.departing { view.removeFromSuperview() }
        let content = composition.content
        content.translatesAutoresizingMaskIntoConstraints = false
        pins = pin(composition.scrolls ? scrolling(content) : content, in: stage)
        if bottom == nil || composition.controls !== controls {
            bottom?.isActive = false
            controls?.removeFromSuperview()
            controls = composition.controls
            if let controls {
                controls.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(controls)
                NSLayoutConstraint.activate([
                    controls.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                    controls.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                    controls.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                ])
            }
            bottom = stage.bottomAnchor.constraint(equalTo: controls?.topAnchor ?? root.bottomAnchor)
            bottom?.isActive = true
        }
        if composition.departing != nil { root.layoutSubtreeIfNeeded() }
        focusStops = composition.orderedFocusStops
        if !replacing && !isVisible && !isMiniaturized && !NSApp.isHidden { makeKeyAndOrderFront(nil) }
        let target = composition.initialFocus ?? focusStops().first
        if makeFirstResponder(target), dispatchingKeyDown {
            (target as? ShowcaseAction)?.showKeyboardFocus()
        }
    }

    private func scrolling(_ content: NSView) -> NSView {
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        pin(content, in: document)
        let scroll = FadingScrollView(document: document)
        let clip = scroll.contentView
        let fit = document.heightAnchor.constraint(equalTo: clip.heightAnchor)
        fit.priority = .defaultLow
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
            fit,
        ])
        return scroll
    }

    @discardableResult
    private func pin(_ child: NSView, in parent: NSView) -> [NSLayoutConstraint] {
        parent.addSubview(child)
        let edges = edges(of: child, on: parent)
        NSLayoutConstraint.activate(edges)
        return edges
    }

    private func edges(of child: NSView, on other: NSView) -> [NSLayoutConstraint] {
        [
            child.leadingAnchor.constraint(equalTo: other.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: other.trailingAnchor),
            child.topAnchor.constraint(equalTo: other.topAnchor),
            child.bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ]
    }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        guard object is NSTextField else { return super.fieldEditor(createFlag, for: object) }
        return editor
    }

    static func containingStop(of responder: NSResponder?, in stops: [NSView]) -> Int? {
        var ancestor = (responder as? NSView)?.superview
        while let view = ancestor {
            if let index = stops.firstIndex(where: { $0 === view }) { return index }
            ancestor = view.superview
        }
        return nil
    }

    static func nextStop(in focusStops: [NSView], window: NSWindow, shift: Bool) -> NSView? {
        let stops = focusStops.filter {
            $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.acceptsFirstResponder
        }
        let current =
            stops.firstIndex { KeyboardFocus.isFocused($0, in: window) }
            ?? containingStop(of: window.firstResponder, in: stops)
        return KeyboardFocus.step(from: current, delta: shift ? -1 : 1, count: stops.count, wrap: true).map {
            stops[$0]
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if isDismissing && event.type == .keyDown { return }
        let afterInput = lifetime?.onInput?(event)
        defer { afterInput?() }
        if event.type == .keyDown, case .tab(let shift) = KeyboardFocus.key(for: event),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            !focusStops().isEmpty
        {
            if let next = Self.nextStop(in: focusStops(), window: self, shift: shift) {
                guard makeFirstResponder(next) else { return }
                (next as? ShowcaseAction)?.showKeyboardFocus()
                (next.enclosingScrollView as? FadingScrollView)?.reveal(next)
            }
            return
        }
        let previous = dispatchingKeyDown
        dispatchingKeyDown = event.type == .keyDown
        defer { dispatchingKeyDown = previous }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    private func beginDismissal() {
        isDismissing = true
        let prepare = onWillDismiss
        onWillDismiss = nil
        prepare?(self)
    }

    func dismiss(keepingPlayback: Bool = false) {
        guard !isDismissing else { return }
        beginDismissal()
        if !keepingPlayback { lifetime?.cancel() }
        Motion.Showcase.dissolve(self) { [weak self] in
            guard self?.lifetime != nil else { return }
            self?.close()
        }
    }

    static func focusTarget<Window>(
        returningTo source: Window?, fallback: Window?, isVisible: (Window) -> Bool
    ) -> Window? {
        if let source, isVisible(source) { return source }
        if let fallback, isVisible(fallback) { return fallback }
        return nil
    }

    func closeWithoutRestoringFocus() {
        onWillDismiss = nil
        returnWindow = nil
        fallbackWindow = nil
        close()
    }

    override func close() {
        beginDismissal()
        let restore = isKeyWindow && NSApp.isActive
        lifetime?.cancel()
        lifetime = nil
        let center = NotificationCenter.default
        center.removeObserver(self, name: .configDidChange, object: nil)
        center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: self)
        center.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        makeFirstResponder(nil)
        focusStops = { [] }
        stage.layer?.removeAllAnimations()
        for view in stage.subviews { view.removeFromSuperview() }
        controls?.removeFromSuperview()
        controls = nil
        super.close()
        if restore {
            Self.focusTarget(returningTo: returnWindow, fallback: fallbackWindow, isVisible: \.isVisible)?
                .makeKeyAndOrderFront(nil)
        }
        onDismiss?()
        onDismiss = nil
    }
}
