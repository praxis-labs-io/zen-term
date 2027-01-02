import ControlProtocol
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageReachTests {
    private nonisolated static let scopedCommands: [ControlCommand] = [
        .pageNavigate, .pageRead, .pageEval, .pageConsole, .pageWait, .paneSnapshot, .pageResize,
        .paneClose,
    ]

    @Test(arguments: scopedCommands)
    func anAgentReachesItsOwnPagesAndItsDescendantsPages(command: ControlCommand) throws {
        let reach = try #require(
            PageReach(
                caller: ControlCaller(pane: 5, cwd: nil), agentAtOrAbove: { _ in "server/t3" },
                parents: { [6: 5, 7: 6, 5: 3, 8: 9, 9: 8] }))

        #expect(!reach.refuses(command, pageOf: PageOwner(agent: "server/t3", opener: 5)))
        #expect(!reach.refuses(command, pageOf: PageOwner(agent: "server/t3", opener: 7)))
        #expect(reach.refuses(command, pageOf: PageOwner(agent: "server/t3", opener: 3)))
        #expect(reach.refuses(command, pageOf: PageOwner(agent: "server/t3", opener: 8)))
        #expect(reach.refuses(command, pageOf: PageOwner(agent: "server/t3", opener: nil)))
        #expect(reach.refuses(command, pageOf: PageOwner(agent: "server/t6", opener: 6)))
        #expect(reach.refuses(command, pageOf: PageOwner(agent: nil, opener: 5)))
    }

    @Test func onlyALocalCallerInAnAgentLineageGetsPageReach() {
        let shell = ControlCaller(pane: 5, cwd: nil)
        let remote = ControlCaller(pane: 5, cwd: nil, terminal: "air/t7")
        #expect(PageReach(caller: shell, agentAtOrAbove: { _ in nil }, parents: { [:] }) == nil)
        #expect(PageReach(caller: nil, agentAtOrAbove: { "server/t\($0)" }, parents: { [:] }) == nil)
        #expect(PageReach(caller: remote, agentAtOrAbove: { "server/t\($0)" }, parents: { [:] }) == nil)
    }
}
