import AppKit

final class ToastPresenter {
    private let pile = ToastPile()
    private let viewport = Viewport()
    /// A `var` so a `toast-duration` edit reaches a presenter built before it.
    private var dismissAfter: TimeInterval

    private let shadowRoom: NSLayoutConstraint
    private let shadowFall: NSLayoutConstraint
    // Defaults to yes, so a caller that cannot tell whether you are here keeps today's behavior.
    private let isPresent: () -> Bool
    private var countdown: (toast: ObjectIdentifier, cancel: MainClock.Cancel)?
    private let clock: MainClock
    private var presenceObservers: [NSObjectProtocol] = []

    init(
        host: NSView, below: NSView? = nil, ceiling: NSLayoutYAxisAnchor? = nil, floor: NSLayoutYAxisAnchor? = nil,
        topInset: CGFloat,
        trailingInset: CGFloat, dismissAfter: TimeInterval = Motion.Linger.toast,
        isPresent: @escaping () -> Bool = { true }, clock: MainClock = TimerClock()
    ) {
        self.dismissAfter = dismissAfter
        self.clock = clock
        self.isPresent = isPresent
        host.addSubview(viewport, positioned: below == nil ? .above : .below, relativeTo: below)
        let document = viewport.mount(pile)
        shadowRoom = pile.leadingAnchor.constraint(equalTo: document.leadingAnchor)
        shadowFall = document.bottomAnchor.constraint(equalTo: pile.bottomAnchor)
        reapplyTheme()
        viewport.onThemeChange = { [weak self] in self?.reapplyTheme() }
        NSLayoutConstraint.activate([
            pile.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
            pile.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -trailingInset),
            viewport.topAnchor.constraint(equalTo: ceiling ?? host.topAnchor),
            viewport.bottomAnchor.constraint(equalTo: floor ?? host.bottomAnchor),
            viewport.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            viewport.widthAnchor.constraint(equalTo: document.widthAnchor),
            shadowRoom, shadowFall,
        ])
        pile.onClear = { [weak self] in self?.dismissAll() }
        pile.onAttentionChange = { [weak self] in self?.updateCountdown() }
        for name in [
            NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification,
            NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification,
        ] {
            presenceObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in self?.presenceChanged()
                })
        }
    }

    isolated deinit {
        presenceObservers.forEach(NotificationCenter.default.removeObserver)
    }

    func reapplyDuration(_ seconds: TimeInterval) { dismissAfter = seconds }

    private func reapplyTheme() {
        let shadow = Theme.current.chrome.shadow(.float)
        shadowRoom.constant = shadow.room
        shadowFall.constant = shadow.room + shadow.drop
    }

    func show(_ content: ToastContent) {
        dispatchPrecondition(condition: .onQueue(.main))
        let toast = ToastView(content: content)
        toast.onClose = { [weak self, weak toast] in
            guard let toast else { return }
            self?.dismiss(toast)
        }
        add(toast, dismissible: true, countsDown: true)
    }

    private func add(_ toast: ToastView, dismissible: Bool, countsDown: Bool) {
        pile.add(toast, dismissible: dismissible, countsDown: countsDown)
        enter(toast)
    }

    private func enter(_ view: NSView) {
        guard pile.isShowing(view), let offscreen = offscreenOffset(of: view) else { return }
        Motion.slideFade(view, appearing: true, from: offscreen)
    }

    private func leave(_ view: NSView, completion: @escaping () -> Void) {
        let wasShowing = pile.isShowing(view)
        pile.release(view)
        guard wasShowing, let offscreen = offscreenOffset(of: view) else {
            return Motion.fade(view, to: 0, completion: completion)
        }
        Motion.slideFade(
            view, appearing: false, from: offscreen, duration: Motion.leaveDuration, completion: completion)
    }

    private func offscreenOffset(of view: NSView) -> CGVector? {
        guard let edge = view.window?.contentView?.bounds.maxX else { return nil }
        return CGVector(dx: edge - view.convert(view.bounds, to: nil).minX, dy: 0)
    }

    // Every pause restarts it, so `auto` is always a whole duration of your attention.
    private func updateCountdown() {
        let counting = pile.counting(watched: isPresent()) as? ToastView
        guard counting.map(ObjectIdentifier.init) != countdown?.toast else { return }
        countdown?.cancel()
        countdown = counting.map { toast in
            let cancel = clock.schedule(after: dismissAfter) { [weak self, weak toast] in
                guard let self, let toast else { return }
                self.countdown = nil
                self.dismiss(toast)
            }
            return (ObjectIdentifier(toast), cancel)
        }
    }

    private func presenceChanged() {
        pile.refreshHover()
        updateCountdown()
    }

    @discardableResult
    func showSticky(
        _ content: ToastContent, actions: [ToastAction], showsClose: Bool = false,
        autoDismiss: Bool = false, dismissible: Bool = true
    ) -> ToastView {
        dispatchPrecondition(condition: .onQueue(.main))
        let toast = ToastView(content: content, actions: actions, showsClose: showsClose)
        add(toast, dismissible: dismissible, countsDown: autoDismiss)
        return toast
    }

    @discardableResult
    func showDismissible(
        _ content: ToastContent,
        actions: (@escaping () -> Void) -> [ToastAction] = { [ToastAction(title: "Dismiss", kind: .cancel, run: $0)] }
    ) -> ToastView {
        weak var toast: ToastView?
        let dismiss: () -> Void = { [weak self] in
            if let toast { self?.dismiss(toast) }
        }
        let shown = showSticky(content, actions: actions(dismiss))
        shown.onClose = dismiss
        toast = shown
        return shown
    }

    func present(card: ShadowCardView) {
        dispatchPrecondition(condition: .onQueue(.main))
        pile.add(card)
        enter(card)
    }

    func bringForward(card: ShadowCardView) {
        dispatchPrecondition(condition: .onQueue(.main))
        pile.bringForward(card)
    }

    func remove(card: ShadowCardView) {
        dispatchPrecondition(condition: .onQueue(.main))
        leave(card) { [weak self, weak card] in
            guard let self, let card else { return }
            self.pile.remove(card)
        }
    }

    private var dismissible: [ToastView] { pile.dismissible.compactMap { $0 as? ToastView } }

    @discardableResult
    func dismissOldest() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let toast = dismissible.first else { return false }
        toast.onClose?()
        return true
    }

    func dismissAll() {
        dispatchPrecondition(condition: .onQueue(.main))
        for toast in dismissible { toast.onClose?() }
    }

    func dismiss(_ toast: ToastView) {
        guard !toast.isDismissing else { return }
        toast.isDismissing = true
        leave(toast) { [weak self, weak toast] in
            guard let self, let toast else { return }
            self.pile.remove(toast)
            toast.onDismissed?()
        }
    }

    var pileForTesting: ToastPile { pile }

    // A fixed height, so nothing jumps mid-animation: resizing a scroll view snaps its clip ahead of its frame.
    private final class Viewport: NSView, ThemeReapplying {
        private let scroll = FadingScrollView()
        private weak var pile: ToastPile?
        var onThemeChange: () -> Void = {}

        func reapplyTheme() { onThemeChange() }

        init() {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
            scroll.verticalScrollElasticity = .none
            scroll.horizontalScrollElasticity = .none
            addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
                scroll.topAnchor.constraint(equalTo: topAnchor),
                scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func mount(_ pile: ToastPile) -> NSView {
            let document = FlippedView()
            document.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(pile)
            scroll.documentView = document
            NSLayoutConstraint.activate([
                document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            ])
            self.pile = pile
            return document
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let pile, let hit = super.hitTest(point), hit === pile || hit.isDescendant(of: pile) else {
                return nil
            }
            return hit
        }
    }
}
