import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
struct MachineChangeTests {
    @Test func eachChange_runsItsMachineVerb_onTheNamedMachine_withJSON() {
        let askpass = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

        #expect(MachineChange.rename(to: "laptop").arguments(machine: "air") == ["rename", "air", "laptop", "--json"])
        #expect(
            MachineChange.logIn(askpass: askpass).arguments(machine: "air") == ["login", "air", "--askpass", "--json"])
        #expect(MachineChange.update.arguments(machine: "air") == ["update", "air", "--json"])
        #expect(MachineChange.remove.arguments(machine: "air") == ["rm", "air", "--json"])
    }

    @Test func onlyALogIn_namesTheAskpassProgram() {
        let askpass = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

        #expect(MachineChange.logIn(askpass: askpass).environment == ["SSH_ASKPASS": askpass.path])
        #expect(MachineChange.logIn(askpass: nil).environment.isEmpty)
        #expect(MachineChange.update.environment.isEmpty)
    }

    @Test func aRefusalPrintedAsJSON_carriesItsKindAndMessage_pastOtherLines() {
        let printed = """
            ssh: connect to host air port 22: Connection refused
            {"error":{"kind":"unreachable","message":"air did not answer","hint":""}}
            """

        #expect(
            ServerEndpoint.refusal(printed: printed) == .refused(kind: "unreachable", message: "air did not answer"))
        #expect(ServerEndpoint.refusal(printed: "error: something broke") == nil)
    }

    @Test func theBuildComesFromTheVersionLine_andIsNilWhenItNamesNone() {
        #expect(ServerEndpoint.build(inVersionLine: "hc 0.1.22 (build 939036122415)\n") == "939036122415")
        #expect(ServerEndpoint.build(inVersionLine: "hc 0.1.22\n") == nil)
        #expect(ServerEndpoint.build(inVersionLine: "hc 0.1.22 (build )\n") == nil)
    }

    @Test func aListedMachine_carriesItsTargetAndBuild_toTheChrome() throws {
        let json: [String: Any] = [
            "id": "c1", "name": "air", "state": "needs_update", "target": "drew@air.local", "build": "abc123",
        ]
        let listed = try #require(ServerMachine(json: json))

        #expect(
            TerminalKit.Machine(listed)
                == TerminalKit.Machine(
                    id: "c1", name: "air", state: .needsUpdate, target: "drew@air.local", build: "abc123"))
        #expect(ServerMachine(json: ["id": "c2", "name": "box", "state": "connected"])?.build == nil)
    }

    @Test func aListedMachinesFacts_reachTheChrome_andAnOlderServersAreNil() throws {
        let json: [String: Any] = [
            "id": "c1", "name": "air", "state": "connected", "home": "/Users/drew", "shell": ["/bin/zsh", "-l"],
            "integration": "/Users/drew/.local/share/zenterm-server", "os": "macos",
        ]
        let listed = TerminalKit.Machine(try #require(ServerMachine(json: json)))
        let older = TerminalKit.Machine(
            try #require(ServerMachine(json: ["id": "c2", "name": "box", "state": "connected", "home": NSNull()])))

        #expect(
            listed.facts
                == MachineFacts(
                    home: "/Users/drew", shell: ["/bin/zsh", "-l"],
                    integration: "/Users/drew/.local/share/zenterm-server"))
        #expect(older.facts == MachineFacts(home: nil, shell: nil, integration: nil))
    }
}
