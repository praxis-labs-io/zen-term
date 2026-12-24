import AppKit

// The app's geometry for an example: on one frame, the sidebar beside the panes and the tab bar under them. The sidebar
// goes on top when narrow. Only what is inside the frame moves.
final class SampleStage: NSView {
    let sidebar: SampleSidebar
    let deck = SampleDeck()
    let tabs = SampleTabStrip()
    private(set) var action: IconButton?
    private lazy var tabsEnd = tabs.trailingAnchor.constraint(equalTo: deck.trailingAnchor)
    private weak var focusAction: IconButton?
    private var focused: Set<ObjectIdentifier> = []
    var focusStops: [NSView] { [sidebar, tabs, focusAction].compactMap { $0 } }

    func setFocusAction(_ button: IconButton?) {
        if let focusAction { trackFocus(focusAction, false) }
        focusAction?.onFocusChange = nil
        focusAction?.isKeyboardFocusable = false
        focusAction?.focusesOnClick = true
        focusAction = button
        button?.isKeyboardFocusable = true
        button?.focusesOnClick = false
        button?.onFocusChange = { [weak self, weak button] held in
            if let button { self?.trackFocus(button, held) }
        }
    }
    // The panes went out of sight or came back.
    var onReducedMotion: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?

    private let appFrame: SampleFrame
    private var tour: SampleTour?
    private lazy var visibility = SampleVisibility(of: deck) { [weak self] isVisible in
        self?.tour?.hold(.hidden, !isVisible)
        self?.onVisibilityChange?(isVisible)
    }
    private var pendingArrivals: [NSView]?
    private var arrivals: [NSView] = []
    private var isStacked: Bool?
    private var placement: [NSLayoutConstraint] = []
    private var pointerArea: NSTrackingArea?

    init(sidebar sections: [SampleSidebar.Section], selection: Int) {
        sidebar = SampleSidebar(sections, selection: selection)
        appFrame = SampleFrame([sidebar, deck, tabs])
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        deck.translatesAutoresizingMaskIntoConstraints = false
        addSubview(appFrame)
        let gutter = ChromeMetrics.windowGutter
        let edge = ChromeMetrics.Spacing.s4
        NSLayoutConstraint.activate([
            appFrame.leadingAnchor.constraint(equalTo: leadingAnchor),
            appFrame.trailingAnchor.constraint(equalTo: trailingAnchor),
            appFrame.topAnchor.constraint(equalTo: topAnchor),
            appFrame.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: appFrame.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: appFrame.topAnchor, constant: edge),
            deck.trailingAnchor.constraint(equalTo: appFrame.trailingAnchor, constant: -gutter),
            tabs.topAnchor.constraint(equalTo: deck.bottomAnchor, constant: ChromeMetrics.footerGap),
            tabs.leadingAnchor.constraint(equalTo: deck.leadingAnchor),
            tabsEnd,
            tabs.bottomAnchor.constraint(equalTo: appFrame.bottomAnchor, constant: -edge),
        ])
        place(stacked: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if stacks(newSize.width) != isStacked { needsUpdateConstraints = true }
    }

    override func updateConstraints() {
        if stacks(bounds.width) != isStacked { place(stacked: stacks(bounds.width)) }
        super.updateConstraints()
    }

    private func stacks(_ width: CGFloat) -> Bool { width > 0 && width < ChromeMetrics.Sample.reflowWidth }

    private func place(stacked: Bool) {
        isStacked = stacked
        NSLayoutConstraint.deactivate(placement)
        let gutter = ChromeMetrics.windowGutter
        let minHeight = ChromeMetrics.Sample.minHeight
        placement =
            stacked
            ? [
                sidebar.trailingAnchor.constraint(equalTo: appFrame.trailingAnchor),
                deck.leadingAnchor.constraint(equalTo: appFrame.leadingAnchor, constant: gutter),
                deck.topAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: gutter),
                appFrame.bottomAnchor.constraint(greaterThanOrEqualTo: deck.topAnchor, constant: minHeight),
            ]
            : [
                sidebar.widthAnchor.constraint(equalToConstant: SidebarView.width),
                sidebar.bottomAnchor.constraint(equalTo: appFrame.bottomAnchor, constant: -gutter),
                deck.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: gutter),
                deck.topAnchor.constraint(equalTo: appFrame.topAnchor, constant: gutter),
                appFrame.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
            ]
        NSLayoutConstraint.activate(placement)
    }

    func addAction(_ button: IconButton) {
        action = button
        appFrame.addSubview(button)
        tabsEnd.isActive = false
        NSLayoutConstraint.activate([
            tabs.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -ChromeMetrics.Spacing.s8),
            button.trailingAnchor.constraint(equalTo: deck.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: tabs.chipCenterYAnchor),
        ])
    }

    // The pieces assemble on the stage's first draw. `panes` arrive in order, the first from above.
    func assemble(_ panes: [NSView]) { pendingArrivals = panes }

    func settle() {
        for view in arrivals { Motion.Sample.settle(view) }
        deck.settle()
    }

    // AppKit attaches the layers on the way to the first draw, which drops an animation added before it.
    override func viewWillDraw() {
        super.viewWillDraw()
        runArrivals()
    }

    private func runArrivals() {
        guard sidebar.layer?.superlayer != nil, let panes = pendingArrivals else { return }
        pendingArrivals = nil
        let followers = tabs.chips.filter { !$0.isCurrent }
        arrivals = [appFrame, sidebar] + panes + [tabs] + followers
        Motion.Sample.arrive(appFrame, as: .frame)
        Motion.Sample.arrive(sidebar, as: .sidebar)
        for (index, pane) in panes.enumerated() { Motion.Sample.arrive(pane, as: .pane(index)) }
        Motion.Sample.arrive(tabs, as: .tabs)
        if let action {
            arrivals.append(action)
            Motion.Sample.arrive(action, as: .tabs)
        }
        for (index, chip) in followers.enumerated() { Motion.Sample.arrive(chip, as: .tab(index)) }
    }

    // The tour waits while the pointer or the keyboard is in the example, the panes are out of sight or motion is reduced.
    func pause(_ tour: SampleTour, center: NotificationCenter = .default) {
        self.tour = tour
        sidebar.onFocusChange = { [weak self] held in
            guard let self else { return }
            trackFocus(sidebar, held)
        }
        tabs.onFocusChange = { [weak self] held in
            guard let self else { return }
            trackFocus(tabs, held)
        }
        center.addObserver(self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    private func trackFocus(_ stop: NSView, _ held: Bool) {
        if held { focused.insert(ObjectIdentifier(stop)) } else { focused.remove(ObjectIdentifier(stop)) }
        tour?.hold(.focus, !focused.isEmpty)
    }

    @objc private func motionChanged() {
        tour?.refreshMotion()
        if Motion.isReduceMotionEnabled() {
            settle()
            onReducedMotion?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        visibility.attach()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        visibility.refresh()
    }

    // Reads the pointer too: AppKit sends no `mouseEntered` for one already here when the stage arrived.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerArea = area
        guard let window else { return }
        tour?.hold(.pointer, visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { tour?.hold(.pointer, true) }
    override func mouseExited(with event: NSEvent) { tour?.hold(.pointer, false) }
}
