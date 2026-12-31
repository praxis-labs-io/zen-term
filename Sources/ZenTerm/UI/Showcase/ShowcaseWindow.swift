import AppKit

// Its own responder chain keeps samples out of the host window's panes and menu targets.
final class ShowcaseWindow: NSWindow, HoverCovering {
    struct Composition {
        // Content already up stays where it is, and shows its own change.
        let content: NSView
        var controls: NSView?
        // Read at each Tab, since a view inside the content can take another's place.
        var focusStops: () -> [NSView] = { [] }
        var initialFocus: NSView?
        // A key nothing in the composition took. False hands it back to the window.
        var onKey: (NSEvent) -> Bool = { _ in false }
        var landing = BrandLanding()
        // It keeps its superview until it removes itself, since moving a Metal layer can block its next drawable.
        var departing: NSView?
    }

    private typealias Size = ChromeMetrics.ShowcaseWindow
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
    private var onKey: (NSEvent) -> Bool = { _ in false }
    private lazy var editor = ChromeTextView.makeFieldEditor()
    private(set) var card: (any ModalOverlay)? {
        didSet {
            guard card !== oldValue else { return }
            tellCoveredControls()
            if card == nil { onUncovered?() }
        }
    }
    private weak var focusUnderCard: NSView?
    var hoverCover: NSView? { card }
    var onUncovered: (() -> Void)?
    var onWillDismiss: ((ShowcaseWindow) -> Void)?
    var onDismiss: (() -> Void)?

    init(title: String, returningTo source: NSWindow?, openingFrame: NSRect? = nil, clock: MainClock = TimerClock()) {
        returnWindow = source
        self.clock = clock
        let preferred = source?.frame ?? openingFrame
        let initial = Size.initialSize
        let room = NSScreen.main?.visibleFrame.size ?? initial
        let scale = min(1, room.width / initial.width, room.height / initial.height)
        let size = NSSize(width: (initial.width * scale).rounded(), height: (initial.height * scale).rounded())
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
        if preferred == nil { center() }
        setFrame(
            HostWindow.frameWithinLimits(preferred ?? frame, for: self, minimumSize: Size.minimumSize), display: false)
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
        let size = Size.minimumSize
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
        if card == nil { makeFirstResponder(nil) }
        let content = composition.content
        let isUp = content.superview === stage
        if let departing = composition.departing {
            NSLayoutConstraint.deactivate(pins)
            NSLayoutConstraint.activate(edges(of: departing, on: root))
        } else if replacing, !isUp, let layer = root.layer {
            Motion.crossfade(layer, duration: Motion.Showcase.departure, whenReduced: true)
        }
        if !isUp {
            for view in stage.subviews where view !== composition.departing { view.removeFromSuperview() }
            content.translatesAutoresizingMaskIntoConstraints = false
            pins = pin(content, in: stage)
        }
        if bottom == nil || composition.controls !== controls {
            bottom?.isActive = false
            controls?.removeFromSuperview()
            controls = composition.controls
            if let controls {
                controls.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(controls, positioned: .above, relativeTo: stage)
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
        focusStops = composition.focusStops
        onKey = composition.onKey
        if !replacing && !isVisible && !isMiniaturized && !NSApp.isHidden { makeKeyAndOrderFront(nil) }
        let target = composition.initialFocus ?? focusStops().first
        if card != nil {
            focusUnderCard = target
        } else if makeFirstResponder(target), dispatchingKeyDown {
            (target as? ShowcaseAction)?.showKeyboardFocus()
        }
    }

    func presentCard(_ card: any ModalOverlay) -> Bool {
        guard !isDismissing, lifetime != nil, self.card == nil, let root = contentView else { return false }
        focusUnderCard = KeyboardFocus.focusedView(in: self)
        card.translatesAutoresizingMaskIntoConstraints = false
        _ = pin(card, in: root)
        self.card = card
        card.focusInitialResponder()
        card.animateIn()
        return true
    }

    func closeCard(_ card: (any ModalOverlay)?) {
        guard let card, card === self.card else { return }
        let focus = focusUnderCard
        focusUnderCard = nil
        self.card = nil
        card.animateOut { card.removeFromSuperview() }
        guard !isDismissing, self.card == nil else { return }
        let target = focus.flatMap { canFocus($0) ? $0 : nil } ?? focusStops().last(where: canFocus)
        if makeFirstResponder(target), dispatchingKeyDown { (target as? ShowcaseAction)?.showKeyboardFocus() }
    }

    private func canFocus(_ view: NSView) -> Bool {
        view.window === self && !view.isHiddenOrHasHiddenAncestor && view.acceptsFirstResponder
    }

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
        if event.type == .keyDown, case .tab(let shift) = KeyboardFocus.key(for: event),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            card.map({ KeyboardFocus.focusedView(in: self)?.isDescendant(of: $0) != true }) ?? !focusStops().isEmpty
        {
            if let card { return card.focusInitialResponder() }
            if let next = Self.nextStop(in: focusStops(), window: self, shift: shift) {
                guard makeFirstResponder(next) else { return }
                (next.enclosingScrollView as? FadingScrollView)?.reveal(next)
                (next as? ShowcaseAction)?.showKeyboardFocus()
            }
            return
        }
        if event.type == .keyDown, KeyboardFocus.key(for: event) == .escape,
            card?.performKeyEquivalent(with: event) == true
        {
            return
        }
        let previous = dispatchingKeyDown
        dispatchingKeyDown = event.type == .keyDown
        defer { dispatchingKeyDown = previous }
        super.sendEvent(event)
    }

    // The content under a card would take its Escape, as a picker does.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        card.map { $0.performKeyEquivalent(with: event) } ?? super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if card != nil || !onKey(event) { super.keyDown(with: event) }
    }

    // Escape backs out of a search and never out of setup, where one press too many would close the window.
    override func cancelOperation(_ sender: Any?) {}

    private func beginDismissal() {
        isDismissing = true
        card?.windowWillTearDown()
        let prepare = onWillDismiss
        onWillDismiss = nil
        prepare?(self)
    }

    func dismiss() {
        guard !isDismissing else { return }
        beginDismissal()
        lifetime?.cancel()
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

    func returnFocus(to target: NSWindow) {
        returnWindow = target
        fallbackWindow = target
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
        onKey = { _ in false }
        stage.layer?.removeAllAnimations()
        for view in stage.subviews { view.removeFromSuperview() }
        controls?.removeFromSuperview()
        controls = nil
        card?.removeFromSuperview()
        card = nil
        super.close()
        if restore {
            Self.focusTarget(returningTo: returnWindow, fallback: fallbackWindow, isVisible: \.isVisible)?
                .makeKeyAndOrderFront(nil)
        }
        onDismiss?()
        onDismiss = nil
    }
}
