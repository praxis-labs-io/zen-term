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
    }

    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

    private func host(_ shown: Shown) -> MachineCards.Host {
        MachineCards.Host(
            actions: MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { _, _ in }, bundledBuild: { nil },
                setup: { [cli, logins] job in
                    MachineSetup(job: job, runner: cli.runner, logins: logins) {
                        MachineLogins.loginAskpass(for: $0, program: Self.zen, socketPath: "/tmp/c.sock")
                    }
                }),
            machines: { shown.listed }, present: { shown.cards.append($0) }, close: {},
            openSettings: { shown.settings.append($0) })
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
}
