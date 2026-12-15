import AppKit
import ControlProtocol
import TerminalKit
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

    @Test func aLaunchOnAnotherMachineSendsNoneOfThisMacsSocketsOrItsToken_andKeepsEveryOtherValue() {
        var launch = TerminalSurfaceConfig(
            command: "/bin/zsh", environment: PaneEnvironment.variables(base: ["EDITOR": "nvim"], token: 7))
        #expect(PaneEnvironment.leavingThisMac(launch).environment == launch.environment, "this Mac keeps them")

        launch.machine = "air"
        let sent = PaneEnvironment.leavingThisMac(launch)

        #expect(sent.environment == ["EDITOR": "nvim"])
        #expect(sent.machine == "air")
    }

    @Test func aTabsPaneAndDrawerShellsAreBothToldBothSockets() {
        var spawned: [RecordingSurface] = []
        let tab = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        defer { tab.shutdown(by: .agent) }
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.start()
        tab.view.layoutSubtreeIfNeeded()

        tab.toggleDrawer(.bottom)

        #expect(spawned.count == 2, "expected the pane and the drawer")
        for surface in spawned {
            #expect(surface.lastConfig?.environment["ZEN_CONTROL_SOCK"] == ControlServer.socketPath)
            #expect(surface.lastConfig?.environment["ZEN_SOCK"] == NavSocketServer.socketPath)
        }
    }
}
