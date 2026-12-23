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
        stage.assemble(render(in: stage, playing: player, on: clock, from: nil))
        let tour = SampleTour(
            clock: clock, every: { [weak self] in self?.pace(atLeast: Motion.Sample.interval, on: clock) },
            advance: { [weak self, weak stage] in
                guard let self, let stage, demo.session.remaining == 0, let edge = demo.tour() else { return }
                render(in: stage, playing: player, on: clock, from: edge)
            })
        let choose = {
            [weak self, weak stage, weak tour] (move: (inout WorkspacesDemo) -> WindowController.SlideEdge?) in
            guard let self, let stage else { return }
            if let edge = move(&demo) { render(in: stage, playing: player, on: clock, from: edge) }
            tour?.restart()
        }
        stage.sidebar.onSelect = { index in choose { $0.selectWorkspace(index) } }
        stage.tabs.onSelect = { index in choose { $0.selectTab(index) } }
        stage.pause(tour)
        self.tour = tour
        context.lifetime.onCancel { [self] in
            tour.cancel()
            player.stop()
            demo.finishSession()
            stage.settle()
            layout?.settle()
        }
        let firstMove = context.direction == .forward ? Motion.Sample.firstMove : Motion.Sample.returnMove
        tour.start(after: pace(atLeast: firstMove, on: clock))
        return ShowcaseWindow.Composition(
            content: SamplePage(
                "Workspaces and machines", subtitle: "Workspaces keep their tabs and panes, on this Mac or over SSH.",
                example: stage),
            scrolls: true, focusStops: stage.focusStops)
    }

    // The tour never cuts off the terminals on screen.
    private func pace(atLeast interval: TimeInterval, on clock: MainClock) -> TimeInterval {
        earliestMove = clock.now + interval
        let remaining = demo.session.remaining
        return remaining == 0 ? interval : max(interval, remaining + Motion.Sample.readingBeat)
    }

    // Counts the reading time from when the terminals finish, which a busy main thread can make later than planned.
    private func readThenMove(on clock: MainClock) {
        guard demo.session.remaining == 0 else { return }
        tour?.start(after: max(Motion.Sample.readingBeat, earliestMove.timeIntervalSince(clock.now)))
    }

    @discardableResult
    private func render(
        in stage: SampleStage, playing player: SampleSessionPlayer, on clock: MainClock,
        from edge: WindowController.SlideEdge?
    ) -> [NSView] {
        let transcripts = player.play(demo.session) { [weak self] in
            self?.demo.session = $0
            if $0.isDrawerOpen { self?.layout?.openDrawer() }
            self?.readThenMove(on: clock)
        }
        let panes = zip(demo.shown.tabs[demo.tab].headers, transcripts).map { SamplePane.make($0, content: $1) }
        stage.settle()
        layout?.settle()
        let next = SampleLayout(panes[0], drawer: panes.dropFirst().first)
        if demo.session.isDrawerOpen { next.openDrawer() }
        layout = next
        stage.deck.show(next, from: edge)
        stage.sidebar.selection = demo.workspace
        stage.tabs.render(
            demo.shown.tabs.map { SampleTabStrip.Tab(title: $0.title, process: $0.headers[0].process) },
            selection: demo.tab)
        return panes.filter { $0.superview != nil }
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
