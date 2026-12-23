import AppKit

final class WorkspacesScreen: OnboardingScreen {
    private(set) var demo = WorkspacesDemo()

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let stage = SampleStage(sidebar: Self.sidebar(demo), selection: demo.workspace)
        stage.assemble(render(in: stage, from: nil))
        let tour = SampleTour(clock: context.lifetime.clock) { [weak self, weak stage] in
            guard let self, let stage, let edge = demo.tour() else { return }
            render(in: stage, from: edge)
        }
        let choose = {
            [weak self, weak stage, weak tour] (move: (inout WorkspacesDemo) -> WindowController.SlideEdge?) in
            guard let self, let stage else { return }
            if let edge = move(&demo) { render(in: stage, from: edge) }
            tour?.restart()
        }
        stage.sidebar.onSelect = { index in choose { $0.selectWorkspace(index) } }
        stage.tabs.onSelect = { index in choose { $0.selectTab(index) } }
        stage.pause(tour)
        context.lifetime.onCancel {
            tour.cancel()
            stage.settle()
        }
        tour.start(after: context.direction == .forward ? Motion.Sample.firstMove : Motion.Sample.returnMove)
        return ShowcaseWindow.Composition(
            content: SamplePage(
                "Workspaces and machines", subtitle: "Workspaces keep their tabs and panes, on this Mac or over SSH.",
                example: stage),
            scrolls: true, focusStops: stage.focusStops)
    }

    @discardableResult
    private func render(in stage: SampleStage, from edge: WindowController.SlideEdge?) -> [NSView] {
        let panes = demo.shown.tabs[demo.tab].panes
        let views = panes.enumerated().map { index, pane in
            SamplePane.make(
                pane.header, content: SampleTranscript(pane.blocks, composer: pane.composer),
                isFocused: panes.count > 1 && index == 0)
        }
        stage.settle()
        stage.deck.show(SampleSplit(views), from: edge)
        stage.sidebar.selection = demo.workspace
        stage.tabs.render(
            demo.shown.tabs.map { SampleTabStrip.Tab(title: $0.title, process: $0.panes[0].header.process) },
            selection: demo.tab)
        return views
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
