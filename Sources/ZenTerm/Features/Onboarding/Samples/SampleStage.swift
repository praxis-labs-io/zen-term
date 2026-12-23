import AppKit

// The app's geometry for an example: the sidebar's card beside the workspace's, which holds the panes and the tab bar
// under them. The sidebar goes on top when narrow. Only what is inside a card moves.
final class SampleStage: NSView {
    let sidebar: SampleSidebar
    let deck = SampleDeck()
    let tabs = SampleTabStrip()
    var focusStops: [NSView] { [sidebar, tabs] }

    private let sidebarCard: SampleCard
    private let workspaceCard: SampleCard
    private var tour: SampleTour?
    private var pendingArrivals: [NSView]?
    private var arrivals: [NSView] = []
    private var isStacked: Bool?
    private var placement: [NSLayoutConstraint] = []
    private var pointerArea: NSTrackingArea?

    init(sidebar sections: [SampleSidebar.Section], selection: Int) {
        sidebar = SampleSidebar(sections, selection: selection)
        sidebarCard = SampleCard([sidebar])
        workspaceCard = SampleCard([deck, tabs])
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        deck.translatesAutoresizingMaskIntoConstraints = false
        for card in [workspaceCard, sidebarCard] { addSubview(card) }
        let gutter = ChromeMetrics.windowGutter
        let edge = ChromeMetrics.Spacing.s4
        NSLayoutConstraint.activate([
            sidebarCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebarCard.topAnchor.constraint(equalTo: topAnchor),
            sidebar.leadingAnchor.constraint(equalTo: sidebarCard.leadingAnchor),
            sidebar.trailingAnchor.constraint(equalTo: sidebarCard.trailingAnchor),
            sidebar.topAnchor.constraint(equalTo: sidebarCard.topAnchor, constant: edge),
            sidebar.bottomAnchor.constraint(equalTo: sidebarCard.bottomAnchor, constant: -gutter),
            workspaceCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            workspaceCard.bottomAnchor.constraint(equalTo: bottomAnchor),
            workspaceCard.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Sample.minHeight),
            deck.leadingAnchor.constraint(equalTo: workspaceCard.leadingAnchor, constant: gutter),
            deck.trailingAnchor.constraint(equalTo: workspaceCard.trailingAnchor, constant: -gutter),
            deck.topAnchor.constraint(equalTo: workspaceCard.topAnchor, constant: gutter),
            tabs.topAnchor.constraint(equalTo: deck.bottomAnchor, constant: ChromeMetrics.footerGap),
            tabs.leadingAnchor.constraint(equalTo: deck.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: deck.trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: workspaceCard.bottomAnchor, constant: -edge),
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
        let gap = ChromeMetrics.windowGutter
        placement =
            stacked
            ? [
                sidebarCard.trailingAnchor.constraint(equalTo: trailingAnchor),
                workspaceCard.leadingAnchor.constraint(equalTo: leadingAnchor),
                workspaceCard.topAnchor.constraint(equalTo: sidebarCard.bottomAnchor, constant: gap),
            ]
            : [
                sidebarCard.widthAnchor.constraint(equalToConstant: SidebarView.width),
                sidebarCard.bottomAnchor.constraint(equalTo: bottomAnchor),
                workspaceCard.leadingAnchor.constraint(equalTo: sidebarCard.trailingAnchor, constant: gap),
                workspaceCard.topAnchor.constraint(equalTo: topAnchor),
            ]
        NSLayoutConstraint.activate(placement)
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
        guard sidebarCard.layer?.superlayer != nil, let panes = pendingArrivals else { return }
        pendingArrivals = nil
        let followers = tabs.chips.filter { !$0.isCurrent }
        arrivals = [sidebarCard, workspaceCard] + panes + [tabs] + followers
        Motion.Sample.arrive(sidebarCard, as: .sidebar)
        Motion.Sample.arrive(workspaceCard, as: .workspace)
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
        center.addObserver(self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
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

    @objc private func occlusionChanged() { tour?.hold(.hidden, window?.occlusionState.contains(.visible) != true) }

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
