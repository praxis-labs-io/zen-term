import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneEnvironmentTests {
    @Test func everyPaneIsToldItsTokenAndBothSockets_overTheWorkspacesOwnValues() {
        let variables = PaneEnvironment.variables(base: ["ZEN_PANE": "1", "EDITOR": "nvim"], token: 7)

        #expect(variables["ZEN_PANE"] == "7")
        #expect(variables[ControlEndpoint.environmentKey] == ControlServer.socketPath)
        #expect(variables["ZEN_CONTROL_SOCK"] == ControlServer.socketPath)
        #expect(variables["ZEN_SOCK"] == NavSocketServer.socketPath)
        #expect(variables["EDITOR"] == "nvim")
    }
}
