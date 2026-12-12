import AppKit
import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineCardsTests {
    private final class Shown {
        var cards: [ModalOverlay] = []
        var settings: [String?] = []
        var listed: [TerminalKit.Machine] = []
        var toasts: [ToastContent] = []
        var closes = 0
        var reconnects: [String] = []
        var reconnectFailure: Error?
    }

    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

    private func host(_ shown: Shown) -> MachineCards.Host {
        MachineCards.Host(
            actions: MachineFormOverlay.Actions(
                change: { _, _ in },
                reconnect: { name, ended in
                    shown.reconnects.append(name)
                    ended(shown.reconnectFailure)
                },
                bundledBuild: { nil },
                setup: { [cli, logins] job in
                    MachineSetup(job: job, runner: cli.runner, logins: logins) {
                        MachineLogins.loginAskpass(for: $0, program: Self.zen, socketPath: "/tmp/c.sock")
                    }
                }),
            machines: { shown.listed }, present: { shown.cards.append($0) }, close: { shown.closes += 1 },
            showToast: { shown.toasts.append($0) }, openSettings: { shown.settings.append($0) })
    }

    @Test func theFormsLogIn_runsInTheSetupCard_thenTheFormComesBackWithTheNewState() async throws {
        let shown = Shown()
        shown.listed = [TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "drew@air.local")]
        let form = MachineCards.form(shown.listed[0], host: host(shown))

        form.connectionForTesting.action.onTap()

        let card = try #require(shown.cards.last as? MachineSetupOverlay)
        await waitUntil("the login to run") { cli.isWaiting }
        guard case .change(.logIn(let askpass?), "air") = cli.calls.last else {
            Issue.record("\(cli.calls)")
            return
        }
        #expect(askpass.environment[ControlEndpoint.askpassTokenKey] != nil, "ssh's questions reach the card")
        #expect(card.messageForTesting == "Logging in to air…")

        shown.listed = [TerminalKit.Machine(id: "c1", name: "air", state: .connected, target: "drew@air.local")]
        cli.finish(.success(AddedMachine(name: "air", target: "air")))
        await waitUntil("the form to come back") { shown.cards.count == 2 }

        let back = try #require(shown.cards.last as? MachineFormOverlay)
        #expect(back.connectionForTesting.word == "Connected")
    }

    @Test func aMachineRemovedDuringTheLogIn_landsOnSettings() async throws {
        let shown = Shown()
        let air = TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "drew@air.local")
        shown.listed = [air]
        let card = MachineCards.logIn(air, host: host(shown))
        await waitUntil("the login to run") { cli.isWaiting }

        shown.listed = []
        card.cancel()

        #expect(shown.cards.isEmpty)
        #expect(shown.settings == [nil])
        cli.finish(.failure(CancellationError()))
    }

    @Test func theAddCardSettingsOpens_returnsToSettings_whenCancelled() {
        let shown = Shown()
        let card = MachineCards.add(host: host(shown))

        card.cancel()

        #expect(shown.settings == [nil])
    }

    private static func air(_ state: TerminalKit.Machine.State) -> TerminalKit.Machine {
        TerminalKit.Machine(id: "c1", name: "air", state: state, target: "drew@air.local")
    }

    @Test func thePalettesReconnect_closesTheCard_dialsTheMachine_andOpensNoCard() {
        let shown = Shown()
        shown.listed = [Self.air(.unreachable)]

        MachineCards.run(.reconnect(machine: "air"), host: host(shown))

        #expect(shown.reconnects == ["air"])
        #expect(shown.closes == 1)
        #expect(shown.cards.isEmpty)
        #expect(shown.toasts.isEmpty)
    }

    @Test func aReconnectFromAPaletteOpenedBeforeTheMachineChanged_dialsNothing() {
        for state in [TerminalKit.Machine.State.connecting, .connected, .needsLogin] {
            let shown = Shown()
            shown.listed = [Self.air(state)]

            MachineCards.run(.reconnect(machine: "air"), host: host(shown))

            #expect(shown.reconnects.isEmpty, "\(state)")
            #expect(shown.closes == 1)
        }
    }

    @Test func aReconnectThatFails_saysWhyInAToast() {
        let shown = Shown()
        shown.listed = [Self.air(.unreachable)]
        shown.reconnectFailure = MachineSetup.ServerGone()

        MachineCards.run(.reconnect(machine: "air"), host: host(shown))

        #expect(shown.toasts.map(\.title) == ["Reconnect Failed"])
        #expect(shown.toasts.first?.message?.hasPrefix("Couldn't reconnect to air: ") == true)
    }

    @Test func thePalettesLogIn_opensTheSetupCard_andDialsNothing() {
        let shown = Shown()

        MachineCards.run(.logIn(machine: "air"), host: host(shown))

        #expect(shown.cards.count == 1 && shown.cards.first is MachineSetupOverlay)
        #expect(shown.reconnects.isEmpty)
        (shown.cards.first as? MachineSetupOverlay)?.cancelButtonForTesting.onTap()
    }
}
