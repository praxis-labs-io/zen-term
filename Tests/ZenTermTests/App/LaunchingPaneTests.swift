import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LaunchingPaneTests {
    @Test func aPaneLaunch_namesItsTerminalAndItsServersSocket() {
        let pane = LaunchingPane(
            environment: [LaunchingPane.terminalKey: "t7", LaunchingPane.socketKey: "/state/dev-app/dev-app.sock"])

        #expect(pane?.terminal == "t7")
        #expect(pane?.socket == "/state/dev-app/dev-app.sock")
    }

    @Test func aFinderLaunch_orAHalfNamedPane_hasNone() {
        #expect(LaunchingPane(environment: [:]) == nil)
        #expect(LaunchingPane(environment: [LaunchingPane.terminalKey: "t7"]) == nil)
        #expect(LaunchingPane(environment: [LaunchingPane.terminalKey: "", LaunchingPane.socketKey: "/s.sock"]) == nil)
        #expect(LaunchingPane(environment: [LaunchingPane.terminalKey: "t7", LaunchingPane.socketKey: ""]) == nil)
    }
}
