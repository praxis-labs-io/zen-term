import AppKit
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane on another machine follows that machine's state, since its stream stays open through a lost line.
@Suite(.leakChecked)
@MainActor
final class ServerTerminalLinkMachineTests {
    private let noServer = URL(fileURLWithPath: "/usr/bin/false")
    private let clock = ManualClock()

    private func cutoffLink() -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(
            surface: GhosttySurface(), server: TerminalServer(executable: noServer, session: nil), pane: "pane 1",
            token: nil, awaitsRelaunchOutcome: false,
            inputCutoff: InputCutoff(delay: 0.2) { [clock] in _ = clock.schedule(after: $0, $1) })
    }

    private func attachment(_ columns: Int, _ rows: Int) -> ServerAttachment {
        ServerAttachment(
            connection: ServerConnection(endpoint: ServerEndpoint(executable: noServer)), address: "t1",
            columns: columns, rows: rows, display: nil, shown: true, onEvent: { _ in })
    }

    @Test func aPaneWhoseStreamStayedOpen_isConnectedAgainWhenItsMachineComesBack() {
        let link = cutoffLink()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)
        _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())

        link.machineWentOffline("air", at: 10)
        #expect(link.state == .unreachable(machine: "air"))
        link.machineCameBack()
        link.surfaceWrote(Data("lost".utf8))
        #expect(link.state == .unreachable(machine: "air"))
        #expect(link.unsentForTesting.isEmpty)

        link.receive(.output(Data("repaint".utf8), at: 11), from: 1)
        #expect(link.state == .connected)
    }

    @Test func aPaneWhoseMachineIsOffline_sendsTyping_onlyToAServerThatHoldsIt() {
        for holds in [true, false] {
            let link = cutoffLink()
            let connection = ServerConnection(endpoint: ServerEndpoint(executable: noServer))
            connection.setHoldsInputForTesting(holds)
            let bound = ServerAttachment(
                connection: connection, address: "t1", columns: 80, rows: 24, display: nil, shown: true,
                onEvent: { _ in })
            _ = bound.bind(1, program: nil, announce: false)
            _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())
            link.machineWentOffline("air", at: 10)

            link.surfaceWrote(Data("ls\r".utf8))

            #expect(link.state == .unreachable(machine: "air"))
            #expect(bound.heldInputForTesting == (holds ? Data("ls\r".utf8) : Data()), "holds: \(holds)")
            #expect(link.unsentForTesting.isEmpty)
        }
    }

    @Test func aRepaintBeforeTheMachineIsListedBack_connectsWhenItIsListed() {
        let link = cutoffLink()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)
        _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())
        link.machineWentOffline("air", at: 10)

        link.receive(.output(Data("repaint".utf8), at: 11), from: 1)
        #expect(link.state == .unreachable(machine: "air"))
        link.machineCameBack()
        #expect(link.state == .connected)
    }

    @Test func aPaneWhoseMachineIsOffline_dropsInput_andReconnectsWhenTheMachineComesBack() {
        let link = cutoffLink()
        let attempt = link.beginAttempt()
        link.machineWentOffline("air", at: 10)
        link.receive(.detached, from: attempt)
        link.surfaceWrote(Data("lost".utf8))

        #expect(link.state == .unreachable(machine: "air"))
        #expect(link.unsentForTesting.isEmpty)
        link.machineCameBack()
        #expect(link.state == .reconnecting)
        link.receive(.reattached, from: attempt)
        #expect(link.state == .connected)
    }

    @Test func aRepaintHandledBeforeTheOfflineEvent_stillCounts_whenItCameAfterItOnTheStream() {
        let link = cutoffLink()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)
        _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())

        link.receive(.output(Data("repaint".utf8), at: 11), from: 1)
        link.machineWentOffline("air", at: 10)
        #expect(link.state == .unreachable(machine: "air"))
        link.machineCameBack()
        #expect(link.state == .connected)
    }

    @Test func outputFromBeforeTheLoss_handledAfterTheOfflineEvent_isNoRepaint() {
        let link = cutoffLink()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)
        _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())

        link.machineWentOffline("air", at: 10)
        link.receive(.output(Data("before".utf8), at: 9), from: 1)
        link.machineCameBack()
        #expect(link.state == .unreachable(machine: "air"))
        link.receive(.output(Data("repaint".utf8), at: 12), from: 1)
        #expect(link.state == .connected)
    }

    @Test func aReattachBeforeTheMachineIsListedBack_leavesThePaneNotConnected() {
        let link = cutoffLink()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)
        let attempt = link.beginAttempt()
        _ = link.bind(bound, attachedAt: (80, 24), attempt: attempt)
        link.machineWentOffline("air", at: 10)

        link.receive(.reattached, from: attempt)
        #expect(link.state == .unreachable(machine: "air"))
        link.machineCameBack()
        link.receive(.output(Data("repaint".utf8), at: 11), from: attempt)
        #expect(link.state == .connected)
    }

    @Test func anOfflineMachine_holdsItsPaneOffline_pastTheInputCutoff() {
        let link = cutoffLink()
        link.linkDropped()
        link.machineWentOffline("air", at: 10)

        clock.advance(by: 0.3)

        #expect(link.state == .unreachable(machine: "air"))
    }

    @Test func aPaneOnThisMac_orOnAMachineStillConnecting_takesNoMachineChange() {
        let machines = [
            Machine(id: "1", name: "air", state: .unreachable), Machine(id: "2", name: "pro", state: .connecting),
            Machine(id: "3", name: "mini", state: .connected), Machine(id: "4", name: "box", state: .needsLogin),
        ]

        #expect(TerminalServer.paneMachineState(for: "air/t7", in: machines) == .wentOffline("air"))
        #expect(TerminalServer.paneMachineState(for: "box/t1", in: machines) == .wentOffline("box"))
        #expect(TerminalServer.paneMachineState(for: "mini/t2", in: machines) == .cameBack)
        #expect(TerminalServer.paneMachineState(for: "pro/t3", in: machines) == nil)
        #expect(TerminalServer.paneMachineState(for: "t7", in: machines) == nil)
    }
}
