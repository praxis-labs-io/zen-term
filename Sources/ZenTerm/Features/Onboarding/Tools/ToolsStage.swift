import AppKit

// The app's window as the tools step shows it: a conversation, its tab, the toolbar and the app's own floats.
final class ToolsStage: NSView {
    enum Action {
        case toggle(ToolsDemo.Tool)
        case minimize
        case dock
        case dockedFromEdge
        case end(ToolsDemo.Tool)
        case selectFile(Int)
    }

    let lazygit = LazygitView()
    var focusStops: [NSView] { [lazygit] + toolButtons }

    private let onAction: (Action) -> Void
    private let makeScratch: () -> NSView
    private let conversation: PanelHostView
    private let panes: ToolsPanes
    private let scene = NSView()
    private let appFrame: SampleFrame
    private let tabs = SampleTabStrip()
    private let floatArea = NSLayoutGuide()
    private lazy var toolbar = ToggleDock(
        onNewTab: {}, onBottom: {}, onRight: {}, toolFloats: [ToolsDemo.lazygit],
        onToolFloat: { [weak self] spec in
            if let tool = ToolsDemo.Tool(id: spec.id) { self?.onAction(.toggle(tool)) }
        }, hiddenButtons: [.newTab, .bottomDrawer, .rightDrawer])
    private weak var toolHeader: PaneHeader?

    func target(_ choice: ToolsDemo.Choice) -> NSView? {
        switch choice {
        case .lazygit: toolbar.floatButton(ToolsDemo.lazygit.id)
        case .scratch: toolbar.floatButton(ToolFloat.scratch.id)
        case .dock: toolHeader?.controlView(.moveToLayout)
        }
    }

    private var place = ToolsDemo.Place()
    private var float: SurfaceFloatOverlay?
    private var leaving: [ToolsDemo.Tool: SurfaceFloatOverlay] = [:]
    private var arrivals: [NSView] = []
    private var isArriving = false

    private var toolButtons: [IconButton] {
        ToolsDemo.Tool.allCases.reversed().compactMap { toolbar.floatButton($0.spec.id) as? IconButton }
    }

    init(conversation: NSView, makeScratch: @escaping () -> NSView, onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
        self.makeScratch = makeScratch
        self.conversation = SamplePane.make(ToolsDemo.claude, content: conversation)
        panes = ToolsPanes(self.conversation)
        appFrame = SampleFrame([scene])
        super.init(frame: .zero)
        lazygit.onSelect = { onAction(.selectFile($0)) }
        for button in toolButtons { button.isKeyboardFocusable = true }
        arrange()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func arrange() {
        for view in [self, scene] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(appFrame)
        for view in [panes, tabs, toolbar] as [NSView] { scene.addSubview(view) }
        scene.addLayoutGuide(floatArea)
        let gutter = ChromeMetrics.windowGutter
        NSLayoutConstraint.activate([
            appFrame.leadingAnchor.constraint(equalTo: leadingAnchor),
            appFrame.trailingAnchor.constraint(equalTo: trailingAnchor),
            appFrame.topAnchor.constraint(equalTo: topAnchor),
            appFrame.bottomAnchor.constraint(equalTo: bottomAnchor),
            appFrame.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Sample.minToolsHeight),
            scene.leadingAnchor.constraint(equalTo: appFrame.leadingAnchor),
            scene.trailingAnchor.constraint(equalTo: appFrame.trailingAnchor),
            scene.topAnchor.constraint(equalTo: appFrame.topAnchor),
            scene.bottomAnchor.constraint(equalTo: appFrame.bottomAnchor),
            panes.leadingAnchor.constraint(equalTo: scene.leadingAnchor, constant: gutter),
            panes.trailingAnchor.constraint(equalTo: scene.trailingAnchor, constant: -gutter),
            panes.topAnchor.constraint(equalTo: scene.topAnchor, constant: gutter),
            tabs.topAnchor.constraint(equalTo: panes.bottomAnchor, constant: ChromeMetrics.footerGap),
            tabs.leadingAnchor.constraint(equalTo: panes.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: -ChromeMetrics.Spacing.s8),
            tabs.bottomAnchor.constraint(equalTo: scene.bottomAnchor, constant: -ChromeMetrics.Spacing.s4),
            toolbar.trailingAnchor.constraint(equalTo: panes.trailingAnchor),
            toolbar.centerYAnchor.constraint(equalTo: tabs.chipCenterYAnchor),
            floatArea.leadingAnchor.constraint(equalTo: panes.leadingAnchor),
            floatArea.trailingAnchor.constraint(equalTo: panes.trailingAnchor),
            floatArea.topAnchor.constraint(equalTo: panes.topAnchor),
            floatArea.bottomAnchor.constraint(equalTo: panes.bottomAnchor),
        ])
    }

    func render(_ demo: ToolsDemo) {
        lazygit.show(demo.files, selection: demo.file)
        tabs.render(
            [
                SampleTabStrip.Tab(
                    title: "Status page", process: ToolsDemo.claude.process,
                    indicator: demo.conversation.remaining > 0 ? .spinner : nil)
            ], selection: 0)
        toolbar.render(
            overlay: OverlayState(), floatID: place.float?.spec.id,
            isLiveInBackground: { id in
                guard let tool = ToolsDemo.Tool(id: id), tool != self.place.float else { return false }
                return demo.running.contains(tool) && !(tool == .scratch && self.place.isDocked)
            })
        for tool in ToolsDemo.Tool.allCases {
            toolbar.floatButton(tool.spec.id)?.setAccessibilityValue(state(of: tool, in: demo))
        }
    }

    private func state(of tool: ToolsDemo.Tool, in demo: ToolsDemo) -> String {
        if place.float == tool { return "Open" }
        if tool == .scratch, place.isDocked { return "Docked" }
        return demo.running.contains(tool) ? "Minimized" : "Closed"
    }

    // Moves from what is on screen to `next`. A move that starts during another lands the docking and picks up the float.
    func show(_ next: ToolsDemo.Place, ending ended: ToolsDemo.Tool? = nil) {
        panes.settle()
        let last = place
        guard next != last else { return }
        place = next
        let keepsKeyboard = window.map { KeyboardFocus.isFocused(lazygit, in: $0) } ?? false
        defer {
            if keepsKeyboard, next.float != .lazygit { window?.makeFirstResponder(toolButtons.last) }
        }
        let covers = next.float != nil
        conversation.floatCoverDidChange(covers)
        if next.isDocked { panes.docked?.floatCoverDidChange(covers) }
        if next.isDocked, !last.isDocked {
            dock(from: last)
            if let tool = next.float {
                panes.docked?.floatCoverDidChange(true)
                openFloat(tool, swapping: false)
            }
        } else if last.isDocked, !next.isDocked {
            guard next.float == .scratch else { return panes.closeDocked() }
            undock(over: last)
        } else if next.float != last.float {
            if let gone = last.float { closeFloat(gone, swapping: covers, ended: ended == gone) }
            if let tool = next.float { openFloat(tool, swapping: last.float != nil) }
        }
    }

    private func dock(from last: ToolsDemo.Place) {
        scene.layoutSubtreeIfNeeded()
        let pane = dockedPane()
        guard last.float == .scratch, let card = float?.cardView, let pose = float?.flightPose ?? restingPose(card)
        else {
            if let tool = last.float { closeFloat(tool, swapping: false, ended: false) }
            leaving.removeValue(forKey: .scratch)?.removeFromSuperview()
            return panes.dock(pane) { [weak self] in
                guard let self else { return }
                onAction(.dockedFromEdge)
            }
        }
        float?.removeFromSuperview()
        float = nil
        panes.dock(pane, from: panes.convert(pose.frame, from: nil))
    }

    private func restingPose(_ card: NSView) -> Motion.FloatFlight.Pose? {
        Motion.FloatFlight.Pose(frame: card.convert(card.bounds, to: nil), opacity: 1)
    }

    private func undock(over last: ToolsDemo.Place) {
        if let tool = last.float { closeFloat(tool, swapping: true, ended: false) }
        let area = panes.bounds
        let spec = ToolFloat.scratch
        let size = NSSize(width: area.width * spec.widthFraction, height: area.height * spec.heightFraction)
        let frame = NSRect(
            x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        panes.undock(to: frame) { [weak self] in self?.mountFloat(.scratch) }
    }

    private func openFloat(_ tool: ToolsDemo.Tool, swapping: Bool) {
        let prior = leaving.removeValue(forKey: tool)
        let pose = prior?.flightPose
        prior?.removeFromSuperview()
        mountFloat(tool).flyIn(from: floatHome(tool), swapping: swapping, resuming: pose)
    }

    @discardableResult
    private func mountFloat(_ tool: ToolsDemo.Tool) -> SurfaceFloatOverlay {
        let header = PaneHeader(
            content: tool == .lazygit ? ToolsDemo.lazygitHeader : ToolsDemo.shell, controls: tool.spec.headerControls
        ) { [weak self] control in
            switch control {
            case .moveToLayout: self?.onAction(.dock)
            case .end: self?.onAction(.end(tool))
            default: self?.onAction(.minimize)
            }
        }
        toolHeader = header
        let overlay = SurfaceFloatOverlay(
            card: tool.spec, content: tool == .lazygit ? lazygit : makeScratch(), header: header,
            isolatesLightShadow: true, onDismiss: { [weak self] in self?.onAction(.minimize) })
        if tool == .lazygit { lazygit.isOpen = true }
        overlay.mount(in: scene, above: toolbar, covering: floatArea)
        float = overlay
        return overlay
    }

    private func closeFloat(_ tool: ToolsDemo.Tool, swapping: Bool, ended: Bool) {
        guard let overlay = float else { return }
        float = nil
        if tool == .lazygit { lazygit.isOpen = false }
        leaving[tool]?.removeFromSuperview()
        leaving[tool] = overlay
        let landed = { [weak self, weak overlay] in
            guard let overlay else { return }
            overlay.removeFromSuperview()
            if self?.leaving[tool] === overlay { self?.leaving[tool] = nil }
        }
        if ended {
            overlay.animateOut(completion: landed)
        } else {
            overlay.flyOut(to: floatHome(tool), swapping: swapping, completion: landed)
        }
    }

    private func dockedPane() -> PanelHostView {
        SamplePane.make(ToolsDemo.shell, content: makeScratch(), controls: [.close], isFocused: true) { [weak self] _ in
            self?.onAction(.end(.scratch))
        }
    }

    private func floatHome(_ tool: ToolsDemo.Tool) -> FloatHome? {
        toolbar.floatButton(tool.spec.id).map { FloatHome(view: $0, edge: .above) }
    }

    // The conversation and the toolbar assemble on the stage's first draw, and the tool opens after them.
    func assemble() { isArriving = true }

    func settle() {
        for view in arrivals { Motion.Sample.settle(view) }
        arrivals = []
        panes.settle()
        if let card = float?.cardView, let layer = card.layer {
            Motion.FloatFlight.cancel(on: card)
            for keyPath in ["transform", "opacity"] { Motion.cancel(layer, keyPath: keyPath) }
        }
        for overlay in leaving.values { overlay.removeFromSuperview() }
        leaving = [:]
    }

    // Attaching layers for the first draw drops an animation added before it, and entering a window drops a pane's veil.
    override func viewWillDraw() {
        super.viewWillDraw()
        guard isArriving, scene.layer?.superlayer != nil else { return }
        isArriving = false
        for pane in [conversation, panes.docked].compactMap({ $0 }) { pane.floatCoverDidChange(place.float != nil) }
        arrivals = [appFrame, conversation, tabs, toolbar]
        Motion.Sample.arrive(appFrame, as: .frame)
        Motion.Sample.arrive(conversation, as: .pane(0))
        Motion.Sample.arrive(tabs, as: .tabs)
        Motion.Sample.arrive(toolbar, as: .tab(0))
    }
}
