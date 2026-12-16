import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct MixedPaneRouteTests {
    @Test(arguments: [ControlCommand.pageRead, .paneClose], [ControlAddress.Pane.name("fixture"), .token(41)])
    func localAppShowingCallerAnswersBeforeStarterRelay(command: ControlCommand, pane: ControlAddress.Pane) async throws
    {
        let app = ControlClient(path: "/app.sock", caller: ControlCaller(pane: 31))
        let connection = try ConnectionOptions.parse([])
        let result = try await PageRoute.relayed(
            command, ControlArgs(pane: pane), connection, local: app, expecting: NoPayload.self,
            find: {
                Issue.record("A relay was looked up despite the local app showing the caller.")
                return nil
            })
        #expect(!result.attempted)
    }

    @Test
    func appWithoutCallerYieldsToStarterRelay() async throws {
        let app = ControlClient(path: "/app.sock", caller: nil)
        let connection = try ConnectionOptions.parse([])
        let relay = AppRelay(server: MachineServer.resolve(environment: [:]), terminal: "t1", core: "mac")
        let result = try await PageRoute.relayed(
            .pageRead, ControlArgs(pane: .token(41)), connection, local: app, expecting: PageResult.self,
            sending: false, find: { relay })
        #expect(result.attempted)
    }
}
