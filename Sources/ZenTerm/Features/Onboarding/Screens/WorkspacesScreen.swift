import AppKit

final class WorkspacesScreen: OnboardingScreen {
    private(set) var demo = WorkspacesDemo()
    private weak var tour: SampleTour?
    private weak var layout: SampleLayout?
    // The soonest the tour leaves what is on screen.
    private var earliestMove = Date.distantPast

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let clock = context.lifetime.clock
        let player = SampleSessionPlayer(clock: clock)
        let stage = SampleStage(sidebar: Self.sidebar(demo), selection: demo.workspace)
        let drawer = IconButton(symbol: DrawerEdge.right.symbol, accessibilityLabel: "Toggle Drawer") {
            [weak self, weak stage] in
            guard let self else { return }
            if demo.session.isExpanded {
                layout?.toggle()
                stage?.action?.isActive = layout?.expanded == true
            } else {
                player.expand()
            }
            self.tour?.interact()
        }
        stage.addAction(drawer)
        let panes = render(in: stage, playing: player, on: clock, from: nil)
        if !context.isLanding { stage.assemble(panes) }
        let tour = SampleTour(
            clock: clock,
            every: { [weak self] in
                guard let self, demo.hasNext else { return nil }
                return pace(atLeast: Motion.Sample.interval, on: clock)
            },
            advance: { [weak self, weak stage] in
                guard let self, let stage, demo.session.remaining == 0, let edge = demo.tour() else { return }
                render(in: stage, playing: player, on: clock, from: edge)
            })
        tour.target = { [weak self, weak stage] in
            guard var next = self?.demo, let stage, next.session.remaining == 0,
                next.tour() != nil
            else { return nil }
            if next.workspace != self?.demo.workspace { return stage.sidebar.target(next.workspace) }
            let chips = stage.tabs.chips
            return chips.indices.contains(next.tab) ? chips[next.tab] : nil
        }
        let choose = {
            [weak self, weak stage, weak tour] (move: (inout WorkspacesDemo) -> WindowController.SlideEdge?) in
            guard let self, let stage else { return }
            if let edge = move(&demo) { render(in: stage, playing: player, on: clock, from: edge) }
            tour?.interact()
        }
        stage.sidebar.onSelect = { index in choose { $0.selectWorkspace(index) } }
        stage.tabs.onSelect = { index in choose { $0.selectTab(index) } }
        stage.pause(tour)
        tour.onHold = { [weak player] held in player?.holdExpansion(held) }
        stage.onReducedMotion = { [weak self] in self?.layout?.settle() }
        self.tour = tour
        _ = SampleInput(tour, in: [stage], lifetime: context.lifetime)
        context.lifetime.onCancel { [self] in
            tour.cancel()
            player.stop()
            demo.finishSession()
            stage.settle()
            layout?.settle()
        }
        let landing = context.isLanding ? stage.landing(panes) : BrandLanding()
        guard demo.hasNext else {
            return composition(stage, landing)
        }
        let firstMove = context.direction == .forward ? Motion.Sample.firstMove : Motion.Sample.returnMove
        tour.start(after: pace(atLeast: firstMove, on: clock))
        return composition(stage, landing)
    }

    private func composition(_ stage: SampleStage, _ landing: BrandLanding) -> ShowcaseWindow.Composition {
        let page = SamplePage(
            "Workspaces and machines", subtitle: "Workspaces keep their tabs and panes, on this Mac or over SSH.",
            example: stage)
        var composition = ShowcaseWindow.Composition(
            content: page, scrolls: true, leadingFocusStops: { [weak stage] in stage?.focusStops ?? [] })
        composition.landing = landing
        composition.landing.parts.append((page.heading, Motion.Brand.Leave.heading))
        return composition
    }

    // The tour never cuts off the terminals on screen.
    private func pace(atLeast interval: TimeInterval, on clock: MainClock) -> TimeInterval {
        earliestMove = clock.now + interval
        let remaining = demo.session.remaining
        return remaining == 0 ? interval : max(interval, remaining + Motion.Sample.readingBeat)
    }

    // Counts the reading time from when the terminals finish, which a busy main thread can make later than planned.
    private func readThenMove(on clock: MainClock) {
        guard demo.hasNext, demo.session.remaining == 0 else { return }
        tour?.start(after: max(Motion.Sample.readingBeat, earliestMove.timeIntervalSince(clock.now)))
    }

    @discardableResult
    private func render(
        in stage: SampleStage, playing player: SampleSessionPlayer, on clock: MainClock,
        from edge: WindowController.SlideEdge?
    ) -> [NSView] {
        layout?.settle()
        layout = nil
        let split = demo.session.isSplit
        let transcripts = player.play(demo.session) { [weak self, weak stage] in
            if $0.isExpanded && self?.demo.session.isExpanded == false {
                stage?.action?.isActive = !split
                self?.layout?.expand()
            }
            self?.demo.session = $0
            self?.readThenMove(on: clock)
        }
        let headers = demo.shown.tabs[demo.tab].headers
        let header = PaneHeader(content: headers[0], controls: split ? [.splitHorizontal] : []) { [weak player] _ in
            player?.expand()
        }
        let main = PanelHostView(content: transcripts[0], header: header, fillsContent: true, onFocusRequest: {})
        let second = headers.count > 1 ? SamplePane.make(headers[1], content: transcripts[1]) : nil
        stage.action?.isHidden = split || second == nil
        stage.setFocusAction(split ? header.controlView(.splitHorizontal) : (second == nil ? nil : stage.action))
        stage.action?.isActive = !split && second != nil && demo.session.isExpanded
        player.expansionTarget = { [weak stage, weak header] in
            split ? header?.controlView(.splitHorizontal) : stage?.action
        }
        stage.settle()
        let next = SampleLayout(main, second: second, stacked: split)
        if demo.session.isExpanded { next.expand() }
        layout = next
        stage.deck.show(next, from: edge)
        stage.sidebar.selection = demo.workspace
        stage.tabs.render(
            demo.shown.tabs.map { SampleTabStrip.Tab(title: $0.title, process: $0.headers[0].process) },
            selection: demo.tab)
        return [main, second].compactMap { $0 }.filter { $0.superview != nil }
    }

    private static func sidebar(_ demo: WorkspacesDemo) -> [SampleSidebar.Section] {
        var next = 0
        let machines = demo.machines.map { machine in
            SampleSidebar.Machine(
                name: machine.name,
                rows: machine.workspaces.map { workspace in
                    defer { next += 1 }
                    return .workspace(id: next, name: workspace.name)
                })
        }
        return [SampleSidebar.Section(title: SidebarSectionItem.workspacesTitle, rows: .machines(machines))]
    }
}
