import AppKit

// The app's geometry for an example: sidebar, panes and the tab bar under them, with the sidebar on top when narrow.
final class SampleStage: NSView {
    let sidebar: SampleSidebar
    let deck = SampleDeck()
    let tabs = SampleTabStrip()
    var focusStops: [NSView] { [sidebar, tabs] }

    private var tour: SampleTour?
    private var pendingArrivals: [NSView]?
    private var isStacked: Bool?
    private var placement: [NSLayoutConstraint] = []
    private var pointerArea: NSTrackingArea?

    init(sidebar sections: [SampleSidebar.Section], selection: Int) {
        sidebar = SampleSidebar(sections, selection: selection)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        deck.translatesAutoresizingMaskIntoConstraints = false
        for view in [deck, tabs, sidebar] { addSubview(view) }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: topAnchor),
            deck.trailingAnchor.constraint(equalTo: trailingAnchor),
            deck.heightAnchor.constraint(
                greaterThanOrEqualToConstant: ChromeMetrics.Sample.minHeight - TabBarView.height
                    - ChromeMetrics.footerGap),
            tabs.topAnchor.constraint(equalTo: deck.bottomAnchor, constant: ChromeMetrics.footerGap),
            tabs.leadingAnchor.constraint(equalTo: deck.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: deck.trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: bottomAnchor),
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
        placement =
            stacked
            ? [
                deck.leadingAnchor.constraint(equalTo: leadingAnchor),
                deck.topAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: ChromeMetrics.Spacing.s16),
            ]
            : [
                deck.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
                deck.topAnchor.constraint(equalTo: topAnchor),
                sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
        NSLayoutConstraint.activate(placement)
    }

    // The pieces assemble on the stage's first draw. `panes` arrive in order, the first from above.
    func assemble(_ panes: [NSView]) { pendingArrivals = panes }

    func settle() {
        for view in [sidebar] + arrivals { Motion.Sample.settle(view) }
        deck.settle()
    }

    private var arrivals: [NSView] = []

    // AppKit attaches the layers on the way to the first draw, which drops an animation added before it.
    override func viewWillDraw() {
        super.viewWillDraw()
        runArrivals()
    }

    private func runArrivals() {
        guard sidebar.layer?.superlayer != nil, let panes = pendingArrivals else { return }
        pendingArrivals = nil
        let followers = tabs.chips.filter { !$0.isCurrent }
        arrivals = panes + [tabs] + followers
        Motion.Sample.arrive(sidebar, as: .sidebar)
        for (index, pane) in panes.enumerated() { Motion.Sample.arrive(pane, as: .pane(index)) }
        Motion.Sample.arrive(tabs, as: .tabs)
        for (index, chip) in followers.enumerated() { Motion.Sample.arrive(chip, as: .tab(index)) }
    }

    // The tour waits while the pointer or the keyboard is in the example, the window is hidden or motion is reduced.
    func pause(_ tour: SampleTour, center: NotificationCenter = .default) {
        self.tour = tour
        var focused: Set<ObjectIdentifier> = []
        let track = { [weak tour] (stop: NSView, held: Bool) in
            if held { focused.insert(ObjectIdentifier(stop)) } else { focused.remove(ObjectIdentifier(stop)) }
            tour?.hold(.focus, !focused.isEmpty)
        }
        sidebar.onFocusChange = { [weak sidebar] held in sidebar.map { track($0, held) } }
        tabs.onFocusChange = { [weak tabs] held in tabs.map { track($0, held) } }
        center.addObserver(
            self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func motionChanged() { tour?.refreshMotion() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification,
            object: window)
        occlusionChanged()
        needsDisplay = true
    }

    @objc private func occlusionChanged() {
        tour?.hold(.hidden, window?.occlusionState.contains(.visible) != true)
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
