import ControlProtocol
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageReplacementTests {
    enum Place: CaseIterable {
        case bottomDrawer, rightDrawer, scratch

        var edge: DrawerEdge? {
            switch self {
            case .bottomDrawer: .bottom
            case .rightDrawer: .right
            case .scratch: nil
            }
        }
        var name: String {
            switch self {
            case .bottomDrawer: "the bottom drawer"
            case .rightDrawer: "the right drawer"
            case .scratch: "Scratch"
            }
        }
        var ownPaneRefusal: String {
            self == .scratch
                ? "This pane is in Scratch, so a page there would end it. Open the page in a drawer."
                : "This pane is \(name), so a page there would end it. Open the page in the other drawer."
        }
        var flag: String { self == .scratch ? "--scratch" : "--drawer" }
    }

    private let shell = 31

    private struct Held {
        let token: Int
        var owner: PageCallerScope.Ownership?
    }

    private var terminal: Held { Held(token: shell) }

    private func page(agent: String? = nil, parent: Int?) -> Held {
        Held(token: 40, owner: PageCallerScope.Ownership(agentID: agent, opener: parent))
    }

    private func scope(of caller: Int, agent: String) -> PageCallerScope? {
        PageCallerScope(
            caller: ControlCaller(pane: caller, cwd: nil), agentAtOrAbove: { _ in agent }, parentOf: { _ in nil })
    }

    private func stakes(running title: String?) -> CloseStakes {
        let panes = title.map {
            [ListResult.Pane(token: shell, drawer: nil, title: $0, cwd: nil, busy: true, agent: nil)]
        }
        return CloseStakes(closesWindow: false, isRunning: title != nil, panes: panes ?? [], floats: [])
    }

    private func refusal(
        _ held: Held, in place: Place, caller: ControlCaller?, force: Bool = false,
        pane: ControlAddress.Pane? = nil, scope: PageCallerScope? = nil, inCallersTab: Bool = true,
        running: String? = nil
    ) -> ControlError? {
        let request = ControlRequest(
            id: 1, cmd: .pageOpen, args: ControlArgs(force: force ? true : nil, pane: pane), caller: caller)
        return PageReplacement(
            held: held.token, owner: held.owner, container: SinglePaneContainer(tab: TabID(1), drawer: place.edge),
            request: request
        ).refusal(scope: scope, inCallersTab: inCallersTab, stakes: { stakes(running: running) })
    }

    private let neighbor = ControlCaller(pane: 5, cwd: nil)

    @Test(arguments: Place.allCases)
    func anIdleShellGivesWay_andARunningProgramOnlyWithForce(_ place: Place) {
        let shell = terminal
        #expect(refusal(shell, in: place, caller: neighbor) == nil)

        let busy = refusal(shell, in: place, caller: neighbor, running: "npm run dev")
        #expect(busy?.code == .refused)
        #expect(busy?.message == "Closing \(place.name) would stop npm run dev.")

        #expect(refusal(shell, in: place, caller: neighbor, force: true, running: "npm run dev") == nil)
    }

    @Test(arguments: Place.allCases, [false, true])
    func theCallersOwnPaneNeverGivesWay(_ place: Place, force: Bool) {
        let own = refusal(terminal, in: place, caller: ControlCaller(pane: shell, cwd: nil), force: force)
        #expect(own?.code == .refused)
        #expect(own?.message == place.ownPaneRefusal)
    }

    @Test(arguments: Place.allCases, [false, true])
    func outsideAPane_whatItHoldsGivesWayOnlyToANamedPanesTab(_ place: Place, force: Bool) {
        for held in [terminal, page(parent: 5)] {
            let unnamed = refusal(held, in: place, caller: nil, force: force)
            #expect(unnamed?.code == .badRequest)
            #expect(
                unnamed?.message
                    == "A page in \(place.name) would replace what it holds. Name a pane of the tab with --pane: "
                    + "outside a pane, zen has no tab of its own.")
            #expect(refusal(held, in: place, caller: nil, force: force, pane: .token(5)) == nil)
        }
    }

    @Test(arguments: Place.allCases, [false, true])
    func fromAnotherMachine_onlyAPageItsPaneOpenedGivesWay(_ place: Place, force: Bool) {
        let remote = ControlCaller(pane: 5, cwd: nil, terminal: "air/t7")
        for held in [terminal, page(parent: 6)] {
            let taken = refusal(held, in: place, caller: remote, force: force)
            #expect(taken?.code == .refused)
            #expect(
                taken?.message
                    == "From another machine, a page replaces only a page its pane opened, and \(place.name) holds "
                    + "another pane.")
        }
        #expect(refusal(page(parent: 5), in: place, caller: remote, force: force) == nil)
    }

    @Test(arguments: Place.allCases, [false, true])
    func anAgentReplacesOnlyAPageItReaches_andLearnsOfAnotherOnlyInItsOwnTab(_ place: Place, force: Bool) {
        let agent = scope(of: 5, agent: "server/t3")
        let others = page(agent: "server/t6", parent: 6)

        let taken = refusal(others, in: place, caller: neighbor, force: force, scope: agent)
        #expect(taken?.code == .refused)
        #expect(
            taken?.message
                == "A page this pane can't replace holds \(place.name). Open yours with --tab in place of \(place.flag)."
        )

        let hidden = refusal(others, in: place, caller: neighbor, force: force, scope: agent, inCallersTab: false)
        #expect(hidden?.code == .notFound)
        #expect(hidden?.message == "No page answers to that address.")

        let own = page(agent: "server/t3", parent: 5)
        #expect(refusal(own, in: place, caller: neighbor, force: force, scope: agent) == nil)
        #expect(refusal(others, in: place, caller: neighbor, force: force) == nil, "a shell caller has no scope")
    }

    @Test(arguments: [
        ControlArgs(dir: .right, drawer: .right), ControlArgs(newTab: true, drawer: .right),
        ControlArgs(width: .fraction(0.5), drawer: .right), ControlArgs(height: .fraction(0.5), drawer: .right),
    ])
    func aDrawerTakesNoOtherPlaceOrSize(_ args: ControlArgs) {
        #expect(
            openRefusal(args)?.message
                == "page.open takes drawer without dir, new_tab, float, width or height: a drawer keeps its edge's size."
        )
        #expect(openRefusal(args)?.code == .badRequest)
    }

    @Test(arguments: [
        ControlArgs(dir: .right, scratch: true), ControlArgs(newTab: true, scratch: true),
        ControlArgs(float: true, scratch: true), ControlArgs(drawer: .right, scratch: true),
        ControlArgs(width: .fraction(0.5), scratch: true), ControlArgs(height: .fraction(0.5), scratch: true),
    ])
    func scratchTakesNoOtherPlaceOrSize(_ args: ControlArgs) {
        #expect(
            openRefusal(args)?.message
                == "page.open takes scratch without dir, new_tab, drawer, float, width or height: Scratch keeps its own "
                + "size.")
        #expect(openRefusal(args)?.code == .badRequest)
    }

    @Test(arguments: [
        ControlArgs(drawer: .right, viewport: .size(width: 390, height: 844)),
        ControlArgs(scratch: true, viewport: .size(width: 390, height: 844)),
    ])
    func aDrawerAndScratchTakeNoViewport(_ args: ControlArgs) {
        #expect(openRefusal(args)?.code == .badRequest)
        #expect(openRefusal(args)?.message.hasPrefix("page.open takes viewport without dir, drawer, scratch,") == true)
    }

    private func openRefusal(_ args: ControlArgs) -> ControlError? {
        var args = args
        args.address = "localhost:3000"
        var answer: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: .pageOpen, args: args)
        ) { answer = $0 }
        guard case .failure(let error)? = answer else { return nil }
        return error
    }
}
