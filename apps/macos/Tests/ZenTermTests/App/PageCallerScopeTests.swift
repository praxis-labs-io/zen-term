import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageCallerScopeTests {
    private nonisolated static let scopedCommands: [ControlCommand] = [
        .pageNavigate, .pageRead, .pageEval, .pageConsole, .pageWait, .paneSnapshot, .pageResize,
        .paneClose,
    ]

    @Test(arguments: scopedCommands)
    func anAgentReachesItsOwnPagesAndItsDescendantsPages(command: ControlCommand) throws {
        let scope = try #require(
            PageCallerScope(
                caller: ControlCaller(pane: 5, cwd: nil), agentAtOrAbove: { _ in "server/t3" },
                parentOf: { [6: 5, 7: 6, 5: 3, 8: 9, 9: 8][$0] }))

        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t3", opener: 5)) == nil)
        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t3", opener: 7)) == nil)
        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t3", opener: 3))?.code == .notFound)
        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t3", opener: 8))?.code == .notFound)
        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t3", opener: nil))?.code == .notFound)
        #expect(scope.refusal(of: command, owner: .init(agentID: "server/t6", opener: 6))?.code == .notFound)
        #expect(scope.refusal(of: command, owner: .init(agentID: nil, opener: 5))?.code == .notFound)
        #expect(scope.refusal(of: command, owner: nil) == nil)

        let refusal = scope.refusal(of: command, owner: .init(agentID: nil, opener: nil))
        #expect(refusal?.message == "You can use only pages you or your helpers opened.")
    }

    @Test func onlyALocalCallerInAnAgentLineageGetsPageScope() {
        let shell = ControlCaller(pane: 5, cwd: nil)
        let remote = ControlCaller(pane: 5, cwd: nil, terminal: "air/t7")
        #expect(PageCallerScope(caller: shell, agentAtOrAbove: { _ in nil }, parentOf: { _ in nil }) == nil)
        #expect(PageCallerScope(caller: nil, agentAtOrAbove: { "server/t\($0)" }, parentOf: { _ in nil }) == nil)
        #expect(PageCallerScope(caller: remote, agentAtOrAbove: { "server/t\($0)" }, parentOf: { _ in nil }) == nil)
    }
}
