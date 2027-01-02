import ControlProtocol
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct RelayedRefusalTests {
    private static let pageCommands: [ControlCommand] = [
        .pageNavigate, .pageRead, .pageEval, .pageConsole, .pageWait, .paneSnapshot, .pageResize, .paneClose,
    ]

    private func code(_ cmd: ControlCommand, _ pane: ControlAddress.Pane?, isOwn: Bool) -> String? {
        controlRelayedRefusal(command: cmd.rawValue, pane: pane?.target, openedByCaller: isOwn)?.code
    }

    @Test func aRelayedCaller_opensAPageBesideItself_butNotBesideAnotherPane() {
        #expect(code(.pageOpen, nil, isOwn: false) == nil)
        #expect(code(.pageOpen, .token(9), isOwn: false) == "refused")
    }

    @Test func aRelayedCaller_reachesThePagesItOpened_only() {
        for cmd in Self.pageCommands {
            #expect(code(cmd, .name("demo"), isOwn: true) == nil)
            #expect(code(cmd, .token(8), isOwn: false) == "not_found")
            #expect(code(cmd, nil, isOwn: false) == "not_found")
        }
    }

    @Test func aRelayedCaller_isRefusedEveryCommandButThePageVerbs() {
        let others = ControlCommand.allCases.filter { $0 != .pageOpen && !Self.pageCommands.contains($0) }
        #expect(others.contains(.view))
        #expect(others.contains(.paneFocus))
        #expect(others.contains(.paneResize))
        for cmd in others { #expect(code(cmd, nil, isOwn: true) == "refused") }
    }
}
