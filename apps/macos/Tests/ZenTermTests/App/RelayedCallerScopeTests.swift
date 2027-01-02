import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct RelayedCallerScopeTests {
    @Test func aRelayedCaller_opensAPageBesideItself_butNotBesideAnotherPane() {
        #expect(RelayedCallerScope.refusal(of: .pageOpen, pane: nil, targetParent: nil, caller: 5) == nil)
        #expect(
            RelayedCallerScope.refusal(of: .pageOpen, pane: .token(9), targetParent: nil, caller: 5)?.code == .refused)
    }

    @Test func aRelayedCaller_reachesThePagesItOpened_only() {
        for cmd in RelayedCallerScope.pageCommands {
            #expect(RelayedCallerScope.refusal(of: cmd, pane: .name("demo"), targetParent: 5, caller: 5) == nil)
            #expect(RelayedCallerScope.refusal(of: cmd, pane: .token(8), targetParent: 6, caller: 5)?.code == .notFound)
            #expect(
                RelayedCallerScope.refusal(of: cmd, pane: .token(8), targetParent: nil, caller: 5)?.code == .notFound)
            #expect(RelayedCallerScope.refusal(of: cmd, pane: nil, targetParent: nil, caller: 5)?.code == .notFound)
        }
    }

    @Test func aRelayedCaller_sizesItsPage_butNotThisMacsPanes() {
        #expect(RelayedCallerScope.refusal(of: .pageResize, pane: .token(8), targetParent: 5, caller: 5) == nil)
        #expect(
            RelayedCallerScope.refusal(of: .paneResize, pane: .token(8), targetParent: 5, caller: 5)?.code == .refused)
    }

    @Test func aRelayedCaller_isRefusedEveryCommandButThePageVerbs() {
        let others = ControlCommand.allCases.filter { $0 != .pageOpen && !RelayedCallerScope.pageCommands.contains($0) }
        #expect(others.contains(.view))
        #expect(others.contains(.paneFocus))
        for cmd in others {
            #expect(RelayedCallerScope.refusal(of: cmd, pane: nil, targetParent: 5, caller: 5)?.code == .refused)
        }
    }
}
