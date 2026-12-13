import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
struct MachineChangeTests {
    private let askpass = LoginAskpass(
        program: URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen"),
        environment: ["ZEN_ASKPASS_TOKEN": "t1", "ZEN_CONTROL_SOCK": "/tmp/zen.sock"])

    @Test func eachChange_runsItsMachineVerb_onTheNamedMachine_withJSON() {

        #expect(MachineChange.rename(to: "laptop").arguments(machine: "air") == ["rename", "air", "laptop", "--json"])
        #expect(
            MachineChange.logIn(askpass: askpass).arguments(machine: "air") == ["login", "air", "--askpass", "--json"])
        #expect(MachineChange.update.arguments(machine: "air") == ["update", "air", "--json"])
        #expect(MachineChange.remove.arguments(machine: "air") == ["rm", "air", "--json"])
    }

    @Test func onlyALogIn_namesTheAskpassProgram_andWhatItNeedsToReachTheAsker() {
        #expect(
            MachineChange.logIn(askpass: askpass).environment == [
                "SSH_ASKPASS": "/Applications/ZenTerm.app/Contents/MacOS/zen", "ZEN_ASKPASS_TOKEN": "t1",
                "ZEN_CONTROL_SOCK": "/tmp/zen.sock",
            ])
        #expect(MachineChange.logIn(askpass: nil).environment.isEmpty)
        #expect(MachineChange.update.environment.isEmpty)
    }

    @Test func anAdd_alwaysLogsInThroughAskpass_andInstallsOnlyWhenAsked() {
        #expect(
            MachineAdd(target: "drew@air.local").arguments(session: nil) == [
                "add", "drew@air.local", "--askpass", "--json",
            ])
        #expect(
            MachineAdd(target: "air", name: "laptop", installs: true).arguments(session: nil) == [
                "add", "air", "--name", "laptop", "--askpass", "--install", "--json",
            ])
    }

    @MainActor
    @Test func eachBuild_addsAMachineInItsOwnSession_andTheReleaseAppInTheDefault() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-add-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hc = folder.appendingPathComponent("hc")
        let recorded = folder.appendingPathComponent("arguments")
        try Data(
            """
            #!/bin/sh
            printf '%s\\n' "$@" >"\(recorded.path)"
            echo '{"name":"air","target":"air"}'

            """.utf8
        ).write(to: hc)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        let bareBuild = URL(fileURLWithPath: "/wt/.build/debug/ZenTerm")
        let builds: [(bundle: String, id: String?, session: String?)] = [
            ("/Applications/ZenTerm.app", "io.praxislabs.zenterm", nil),
            ("/Applications/ZenTerm Dev.app", "io.praxislabs.zenterm.dev", "dev-app"),
            ("/wt/.build/debug", nil, "build-d608a39a"),
        ]

        for build in builds {
            let flavor = SocketFlavor.name(
                bundleURL: URL(fileURLWithPath: build.bundle), bundleIdentifier: build.id, executable: bareBuild)
            let server = TerminalServer(executable: hc, session: ServerIdentity.session(flavor: flavor))

            _ = try await server.add(MachineAdd(target: "air"), askpass: nil)

            let passed = try String(contentsOf: recorded, encoding: .utf8).split(separator: "\n").map(String.init)
            let session = build.session.map { ["--session", $0] } ?? []
            #expect(passed == ["machine", "add", "air"] + session + ["--askpass", "--json"], "\(build.bundle)")
        }
    }

    @Test func anAddedMachine_readsWhatItStillNeeds_fromThePrintedRecord() {
        let printed = Data(
            #"{"name":"box","target":"me@box","os":"linux","keeps_running_after_logout":false,"logout_linger_user":"me","version":"0.1"}"#
                .utf8)

        #expect(
            AddedMachine(printed: printed)
                == AddedMachine(
                    name: "box", target: "me@box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me"))
        #expect(
            AddedMachine(printed: Data(#"{"name":"air","target":"air","keeps_running_after_logout":null}"#.utf8))
                == AddedMachine(name: "air", target: "air"))
        #expect(AddedMachine(printed: Data("added air".utf8)) == nil)
    }

    @Test func onlyAMissingOrOldServer_needsAnInstall() {
        #expect(MachineRefused(kind: "hc_missing", message: "").needsInstall)
        #expect(MachineRefused(kind: "incompatible", message: "").needsInstall)
        #expect(!MachineRefused(kind: "needs_login", message: "").needsInstall)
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
        let linuxFacts = ServerMachineFacts(home: nil, shell: nil, integration: nil, os: "linux")
        let listed = TerminalKit.Machine(try #require(ServerMachine(json: json)))
        let older = TerminalKit.Machine(
            try #require(ServerMachine(json: ["id": "c2", "name": "box", "state": "connected", "home": NSNull()])))

        #expect(
            listed.facts
                == MachineFacts(
                    home: "/Users/drew", shell: ["/bin/zsh", "-l"],
                    integration: "/Users/drew/.local/share/zenterm-server", os: "macos"))
        #expect(older.facts == MachineFacts(home: nil, shell: nil, integration: nil))
        let linux = TerminalKit.Machine(ServerMachine(id: "c3", name: "box", state: "connected", facts: linuxFacts))
        #expect(linux.runsNoApp, "a Linux machine read as one that shows its own panes")
        #expect(!listed.runsNoApp, "a Mac read as a machine no app runs on")
        #expect(!older.runsNoApp, "a machine that reports no operating system read as one no app runs on")
    }

    @Test func aLogIn_thatLeavesTheMachineUnconnected_isRefused_withWhy() {
        let login = MachineChange.logIn(askpass: nil)
        func printed(_ json: String) -> Data { Data(json.utf8) }

        #expect(login.unconnected(printed: printed(#"{"name":"air","state":"connected"}"#)) == nil)
        #expect(
            login.unconnected(printed: printed(#"{"name":"air","state":"needs_update","since_ms":1}"#))
                == MachineRefused(kind: "needs_update", message: "its ZenTerm Server needs an update"))
        #expect(
            login.unconnected(printed: printed(#"{"name":"air","state":"unreachable","why":"no route to host"}"#))
                == MachineRefused(kind: "unreachable", message: "no route to host"))
        #expect(login.unconnected(printed: printed("logged in"))?.kind == "unknown")
        #expect(MachineChange.update.unconnected(printed: printed(#"{"machine":"air"}"#)) == nil)
    }

    @Test func aMachineDeadline_spendsNoTimeWhilePaused() {
        let clock = OSAllocatedUnfairLock<UInt64>(initialState: 0)
        let deadline = MachineDeadline(unattended: 10) { clock.withLock { $0 } }
        let second: UInt64 = 1_000_000_000
        #expect(deadline.ends().uptimeNanoseconds == 10 * second)

        clock.withLock { $0 = 4 * second }
        deadline.pause()
        deadline.pause()
        #expect(deadline.ends() == .distantFuture)
        clock.withLock { $0 = 700 * second }
        deadline.resume()

        #expect(deadline.ends().uptimeNanoseconds == 706 * second, "the 696 seconds paused do not count")
    }

    @Test func aCancelledMachineDeadline_isUpNow_evenWhilePaused() {
        let deadline = MachineDeadline(unattended: 600) { 5_000_000_000 }
        deadline.pause()
        #expect(!deadline.isCancelled)

        deadline.cancel()

        #expect(deadline.isCancelled)
        #expect(deadline.ends().uptimeNanoseconds == 0)
    }

    @Test func aTargetWithAPort_isStoredAsTheServerWritesIt() {
        #expect(MachineAdd.storedTarget("can@10.0.0.7:4396") == "ssh://can@10.0.0.7:4396")
        #expect(MachineAdd.storedTarget("rohan:2222") == "ssh://rohan:2222")
        for unchanged in [
            "rohan", "can@rohan", "ssh://can@rohan:2222", "can@fe80::1", "[::1]:22x", "can@rohan:", "can@:2222",
        ] {
            #expect(MachineAdd.storedTarget(unchanged) == unchanged)
        }
    }

    @Test func aDialThatEndsUnconnected_isRefused_withTheServersReason() throws {
        let view = { (json: String) in MachineRefused.unconnected(reported: Data(json.utf8)) }

        #expect(view(#"{"state": "connected"}"#) == nil)
        #expect(
            view(#"{"state": "unreachable", "why": "ssh: connect to host air port 22: Connection refused"}"#)
                == MachineRefused(kind: "unreachable", message: "ssh: connect to host air port 22: Connection refused"))
        #expect(view(#"{"state": "needs_login"}"#)?.message == "it needs a login")
        #expect(view("{}")?.message == "the server said nothing about the connection")
    }
}
