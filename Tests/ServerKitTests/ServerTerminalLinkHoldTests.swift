import AppKit
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked)
struct ServerTerminalLinkHoldTests {
    private func link() -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(
            surface: GhosttySurface(),
            server: TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil),
            pane: "pane 1", token: nil, awaitsRelaunchOutcome: false, inputCutoff: InputCutoff())
    }

    @Test func inputMadeDuringAHoldIsSentOnRelease_inOrder_beforeLaterInput() {
        let link = link()
        link.surfaceWrote(Data("a".utf8))
        link.holdInput()
        link.surfaceWrote(Data("\u{16}".utf8))
        link.surfaceWrote(Data("b".utf8))

        #expect(link.unsentForTesting == Data("a".utf8))
        link.releaseInput()
        link.surfaceWrote(Data("c".utf8))

        #expect(link.unsentForTesting == Data("a\u{16}bc".utf8))
    }

    @Test func overlappingHoldsSendOnlyOnceTheLastEnds() {
        let link = link()
        link.holdInput()
        link.surfaceWrote(Data("x".utf8))
        link.holdInput()
        link.surfaceWrote(Data("y".utf8))

        link.releaseInput()
        #expect(link.unsentForTesting.isEmpty)
        link.releaseInput()
        #expect(link.unsentForTesting == Data("xy".utf8))
    }

    @Test func aPaneNamesItsMachineOnlyWhileConnectedToATerminalThere() {
        let remote = link()
        remote.address = "air/t3"
        let local = link()
        local.address = "t3"

        #expect(remote.connectedMachine == "air")
        #expect(local.connectedMachine == nil)
        remote.machineWentOffline("air", at: 0)
        #expect(remote.connectedMachine == nil)
        remote.linkDropped()
        #expect(remote.connectedMachine == nil)
    }

    @Test func aReleasedHoldSendsOnce() {
        let sends = OSAllocatedUnfairLock(initialState: 0)
        let held = HeldPaneInput(machine: "air") { sends.withLock { $0 += 1 } }

        held.release()
        held.release()

        #expect(sends.withLock { $0 } == 1)
    }
}
