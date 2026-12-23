import AppKit

final class WorkspacesScreen: OnboardingScreen {
    private(set) var demo = WorkspacesDemo()

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let clock = context.lifetime.clock
        let player = SampleSessionPlayer(clock: clock)
        let stage = SampleStage(sidebar: Self.sidebar(demo), selection: demo.workspace)
        stage.assemble(render(in: stage, playing: player, from: nil))
        let tour = SampleTour(
            clock: clock, every: { [weak self] in self?.pace(atLeast: Motion.Sample.interval) },
            advance: { [weak self, weak stage] in
                guard let self, let stage, let edge = demo.tour() else { return }
                render(in: stage, playing: player, from: edge)
            })
        let choose = {
            [weak self, weak stage, weak tour] (move: (inout WorkspacesDemo) -> WindowController.SlideEdge?) in
            guard let self, let stage else { return }
            if let edge = move(&demo) { render(in: stage, playing: player, from: edge) }
            tour?.restart()
        }
        stage.sidebar.onSelect = { index in choose { $0.selectWorkspace(index) } }
        stage.tabs.onSelect = { index in choose { $0.selectTab(index) } }
        stage.pause(tour)
        context.lifetime.onCancel { [self] in
            tour.cancel()
            player.stop()
            demo.finishSession()
            stage.settle()
        }
        tour.start(
            after: pace(
                atLeast: context.direction == .forward ? Motion.Sample.firstMove : Motion.Sample.returnMove))
        return ShowcaseWindow.Composition(
            content: SamplePage(
                "Workspaces and machines", subtitle: "Workspaces keep their tabs and panes, on this Mac or over SSH.",
                example: stage),
            scrolls: true, focusStops: stage.focusStops)
    }

    // The tour never cuts off the terminals on screen.
    private func pace(atLeast interval: TimeInterval) -> TimeInterval {
        let remaining = demo.session.remaining
        return remaining == 0 ? interval : max(interval, remaining + Motion.Sample.readingBeat)
    }

    @discardableResult
    private func render(
        in stage: SampleStage, playing player: SampleSessionPlayer, from edge: WindowController.SlideEdge?
    ) -> [NSView] {
        let transcripts = player.play(demo.session) { [weak self] in self?.demo.session = $0 }
        let headers = demo.shown.tabs[demo.tab].headers
        let panes = zip(headers, transcripts).enumerated().map { index, pane in
            SamplePane.make(pane.0, content: pane.1, isFocused: headers.count > 1 && index == 0)
        }
        stage.settle()
        stage.deck.show(SampleSplit(panes), from: edge)
        stage.sidebar.selection = demo.workspace
        stage.tabs.render(
            demo.shown.tabs.map { SampleTabStrip.Tab(title: $0.title, process: $0.headers[0].process) },
            selection: demo.tab)
        return panes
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
