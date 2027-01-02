import AppKit
import Testing
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

private final class UnservedSurface: NSObject, TerminalSurface, TerminalSurfaceDelegate {
    let view = NSView()
    weak var delegate: TerminalSurfaceDelegate?
    var title = ""
    var isFocused = false
    private(set) var isStarted = false
    private(set) var exited = false
    private(set) var failedToStart = false
    var hasTakenInput = false
    func start(_ config: TerminalSurfaceConfig) { isStarted = true }
    func focus() {}
    func terminate(by closer: TerminalCloser) {}
    func paste(_ text: String) {}
    func submit() {}
    func press(_ key: TerminalKey) {}
    func copySelection() -> String? { nil }
    func scroll(_ command: TerminalScroll) {}
    func text(lastLines count: Int) -> String? { nil }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { exited = true }
    func surfaceDidFailToStart(_ s: TerminalSurface) { failedToStart = true }
}

@MainActor
final class TerminalServerRequestTests: XCTestCase {
    func test_liveTerminalsLeaveOutFinishedOnes_andOnesHereLeaveOutAnotherMachines() throws {
        func record(_ address: String, _ state: String) -> String {
            #"{"address":"\#(address)","state":"\#(state)","argv":[],"cwd":"/w","labels":{},"cols":80,"rows":24}"#
        }
        let json = "[\(record("t1", "live")),\(record("t2", "finished")),\(record("rohan/t7", "live"))]"
        let listed = try JSONDecoder().decode([ServerTerminal].self, from: Data(json.utf8))

        let live = TerminalServer.live(listed)
        XCTAssertEqual(live.map(\.address), ["t1", "rohan/t7"])
        XCTAssertEqual(live.filter(\.isOnThisMachine), [LiveTerminal(address: "t1", cwd: "/w", labels: [:])])
    }

    func test_aParentLabel_isItsAddressBesideItsChild_andItsMachinesServerIdElsewhere_andReadsBackAsThisMacNamesIt() {
        let ids = [nil: "mac", "air": "AIR", "pro": "PRO"] as [String?: String]
        let names: (String) -> String?? = { id in
            switch id {
            case "mac": return .some(nil)
            case "AIR": return .some("air")
            case "PRO": return .some("pro")
            default: return nil
            }
        }
        let cases: [(parent: String, child: String?, label: String, childAt: String)] = [
            ("t1", nil, "t1", "t3"),
            ("air/t1", "air", "t1", "air/t3"),
            ("t1", "air", "mac/t1", "air/t3"),
            ("air/t1", nil, "AIR/t1", "t3"),
            ("pro/t1", "air", "PRO/t1", "air/t3"),
        ]
        for (parent, child, label, childAt) in cases {
            XCTAssertEqual(TerminalServer.parentLabel(of: parent, forChildOn: child, id: { ids[$0] }), label, parent)
            XCTAssertEqual(TerminalAddress.labeled(label, besideTerminalAt: childAt, name: names), parent, label)
        }
        XCTAssertEqual(
            TerminalAddress.labeled("AIR/t1", besideTerminalAt: "t3", name: { $0 == "AIR" ? .some("air2") : nil }),
            "air2/t1", "a renamed machine lost its child's parent")
        XCTAssertNil(TerminalAddress.labeled("GONE/t1", besideTerminalAt: "t3", name: names))
        XCTAssertNil(TerminalServer.parentLabel(of: "t1", forChildOn: "air", id: { _ in nil }))
    }

    func test_aChildWaitsOnTheParentItsLatestLabelsName_only() {
        final class Child {}
        let child = Child()
        var waits = ParentWaits<Child>()

        waits.set(child, waitingOn: "t1", labels: ["zen.parent": "t1"])
        waits.set(child, waitingOn: "t2", labels: ["zen.parent": "t2"])

        XCTAssertTrue(waits.take("t1").isEmpty, "a child came back under a parent its labels no longer name")
        waits.set(child, waitingOn: nil, labels: [:])
        XCTAssertTrue(waits.take("t2").isEmpty, "a child whose labels name no parent still waited")
        waits.set(child, waitingOn: "t3", labels: ["zen.parent": "t3"])
        XCTAssertEqual(waits.take("t3").map(\.labels), [["zen.parent": "t3"]])
        XCTAssertTrue(waits.take("t3").isEmpty)
        waits.set(child, waitingOn: "air/t4", labels: ["zen.parent": "AIR/t4"])
        waits.renameParents { $0 == "air/t4" ? "air2/t4" : nil }
        XCTAssertEqual(waits.take("air2/t4").count, 1, "a renamed machine's parent never woke its child")
    }

    func test_aRunsParent_goesWhenHereOrOnItsMachine_asCallerHereOrAsThatMachinesOwnAddress() {
        var request = TerminalRunRequest(argv: ["/bin/sh"])
        XCTAssertTrue(
            Set(request.params.keys).isDisjoint(with: ["caller", "parent", "outlive_parent"]))

        request.setParent("t3")
        request.outlivesParent = true

        XCTAssertEqual(request.params["caller"] as? String, "t3")
        XCTAssertNil(request.params["parent"])
        XCTAssertEqual(request.params["outlive_parent"] as? Bool, true)
        request.on = "air"
        request.setParent("air/t3")
        XCTAssertNil(request.params["caller"], "a parent on the run's own machine went as a relayed caller")
        XCTAssertEqual(request.params["parent"] as? String, "t3")
        request.on = "pro"
        request.setParent("air/t3")
        XCTAssertTrue(Set(request.params.keys).isDisjoint(with: ["caller", "parent"]), "a parent on another machine")
        request.setParent("t1")
        XCTAssertEqual(request.params["caller"] as? String, "t1", "a parent here, a run on pro")
        XCTAssertNil(request.params["parent"])
        request.on = nil
        request.setParent("air/t3")
        XCTAssertTrue(Set(request.params.keys).isDisjoint(with: ["caller", "parent"]), "a run here, a parent on air")
    }

    func test_anAddedMachinesTerminalIsAnAgentToo_byItsAddressHere() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let blocked = ServerProgramStatus(report: .init(state: "blocked"), turn: 0)

        server.statusChanged("laptop/t3", blocked)
        server.statusChanged("t3", blocked)

        XCTAssertEqual(Set(server.programStatuses.keys), ["laptop/t3", "t3"])
    }

    func test_awakeHoldsGatherEveryMachines_andReportEachChangeOnce() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        var reports = 0
        server.onAwakeHoldsChanged = { reports += 1 }

        server.awakeChanged("t1", true)
        server.awakeChanged("air/t3", true)
        server.awakeChanged("air/t3", true)
        server.awakeChanged("t1", false)

        XCTAssertEqual(server.awakeHolds, ["air/t3"])
        XCTAssertEqual(reports, 3)
    }

    func test_theServersFirstMachineListIsReported_evenAnEmptyOne_andAnUnchangedOneIsNot() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        var reports = 0
        server.onMachinesChanged = { reports += 1 }
        XCTAssertFalse(server.hasListedMachines)

        server.machinesChanged([], at: 0)
        server.machinesChanged([], at: 0)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)

        XCTAssertTrue(server.hasListedMachines)
        XCTAssertEqual(reports, 2)
    }

    private let config = TerminalSurfaceConfig(
        command: "/bin/zsh", args: ["-l", "-i"], workingDirectory: URL(fileURLWithPath: "/tmp/work"),
        environment: ["ZEN_PANE": "7"])
    private let remote = MachineFacts(
        home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: "/home/deploy/.local/share/zenterm-server")

    private func request(on machine: MachineFacts, thisMac: [String: String]?) -> TerminalRunRequest {
        TerminalServer.request(
            running: "/bin/zsh", for: config, labels: ["zen.tab": "3"], on: machine, thisMac: thisMac)
    }

    func test_aRunOnAnotherMachineSendsNoVariableFromTheAppsEnvironment() {
        let request = request(on: remote, thisMac: nil)
        let integration = shellIntegrationLaunch(
            argv: ["/bin/zsh", "-l", "-i"], on: remote, thisMachine: nil, appBin: nil)

        XCTAssertEqual(Set(request.environment.keys), Set(integration.environment.keys).union(["ZEN_PANE"]))
        for key in ["PATH", "HOME", "TMPDIR", "USER", "SHELL", "GHOSTTY_BIN_DIR"] {
            XCTAssertNil(request.environment[key], key)
        }
        XCTAssertEqual(request.environment["ZEN_PANE"], "7")
        XCTAssertEqual(request.environment["ZDOTDIR"], "/home/deploy/.local/share/zenterm-server/shell-integration/zsh")
        XCTAssertEqual(request.environment["GHOSTTY_RESOURCES_DIR"], "/home/deploy/.local/share/zenterm-server")
        XCTAssertEqual(request.argv, ["/bin/zsh", "-l", "-i"])
        XCTAssertEqual(request.cwd, "/tmp/work")
        XCTAssertEqual(request.labels, ["zen.tab": "3"])
    }

    func test_aRunOnAnotherMachineNamesThatMachinesBinaries_andLeavesItsPathToItsServer() {
        var machine = remote
        machine.bin = "/Applications/ZenTerm.app/Contents/MacOS"

        let request = request(on: machine, thisMac: nil)

        XCTAssertEqual(request.environment["GHOSTTY_BIN_DIR"], "/Applications/ZenTerm.app/Contents/MacOS")
        XCTAssertNil(request.environment["PATH"])
    }

    func test_aRunOnThisMacSendsTheAppsPathAndNothingElseOfTheApps() throws {
        let bin = try XCTUnwrap(ShellIntegrationLaunch.executableDirectory)
        let resources = try XCTUnwrap(TerminalKitResources.ghosttyResourcesPath, "ghostty resources are not staged")
        let app = [
            "PATH": "/app/bin:/usr/bin", "HOME": "/Users/nobody", "TMPDIR": "/var/tmp/app", "LANG": "C",
            "ZDOTDIR": "/Users/nobody/zsh",
        ]
        let request = request(
            on: MachineFacts(home: "/Users/nobody", shell: nil, integration: resources, bin: "/elsewhere"), thisMac: app
        )

        for key in ["HOME", "TMPDIR", "LANG"] {
            XCTAssertNil(request.environment[key], key)
        }
        XCTAssertEqual(request.environment["PATH"], "/app/bin:/usr/bin:" + bin)
        XCTAssertEqual(request.environment["GHOSTTY_BIN_DIR"], bin)
        XCTAssertEqual(request.environment["ZDOTDIR"], resources + "/shell-integration/zsh")
        XCTAssertEqual(request.environment["GHOSTTY_ZSH_ZDOTDIR"], "/Users/nobody/zsh", "zsh gets its own ZDOTDIR back")
        XCTAssertEqual(request.environment["ZEN_PANE"], "7")
    }

    func test_aConfigNamingAMachine_runsOnIt_withItsListedFacts_andNoneOfTheAppsVariables() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let facts = ServerMachineFacts(
            home: "/home/deploy", shell: ["/usr/bin/zsh", "-l"], integration: "/home/deploy/.local/share/zenterm-server"
        )
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected", facts: facts)], at: 0)
        var config = config
        config.machine = "air"

        let request = server.runRequest(running: "/bin/zsh", for: config, labels: [:])

        XCTAssertEqual(request.on, "air")
        XCTAssertEqual(request.params["on"] as? String, "air")
        XCTAssertNil(request.environment["PATH"])
        XCTAssertEqual(request.environment["ZDOTDIR"], "/home/deploy/.local/share/zenterm-server/shell-integration/zsh")
        XCTAssertEqual(request.cwd, "/tmp/work")
        config.machine = nil
        let here = server.runRequest(running: "/bin/zsh", for: config, labels: [:])
        XCTAssertNil(here.on)
        XCTAssertNil(here.params["on"])
    }

    func test_aPaneOnALinuxMachine_startsBashAtBinBashWithTheIntegration_andItsTerminfo() throws {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let data = "/home/deploy/.local/share/zenterm-server"
        let facts = ServerMachineFacts(
            home: "/home/deploy", shell: ["/bin/bash"], integration: data, os: "linux",
            terminfo: "/home/deploy/.terminfo")
        server.machinesChanged([ServerMachine(id: "1", name: "box", state: "connected", facts: facts)], at: 0)
        var config = TerminalSurfaceConfig(command: "/bin/bash", args: ["-l", "-i"])
        config.machine = "box"

        let request = server.runRequest(running: "/bin/bash", for: config, labels: [:])

        XCTAssertEqual(Array(request.argv.prefix(2)), ["/bin/sh", "-c"])
        XCTAssertTrue(try XCTUnwrap(request.argv.last).contains("exec '/bin/bash' '--posix' '-l' '-i'"))
        XCTAssertEqual(request.environment["GHOSTTY_RESOURCES_DIR"], data)
        XCTAssertEqual(request.environment["TERMINFO"], "/home/deploy/.terminfo")
        XCTAssertEqual(request.environment["TERM"], "xterm-256color")
    }

    func test_aPaneOnAnotherMachine_thatTheServerCannotRun_endsInsteadOfStartingOnThisMac() {
        let onAir = UnservedSurface()
        onAir.delegate = onAir
        let here = UnservedSurface()
        var config = TerminalSurfaceConfig(command: "/bin/zsh", args: ["-l", "-i"])

        config.machine = "air"
        TerminalServer.startDirect(onAir, config)
        config.machine = nil
        TerminalServer.startDirect(here, config)

        XCTAssertFalse(onAir.isStarted)
        XCTAssertTrue(onAir.exited)
        XCTAssertTrue(here.isStarted)
    }

    func test_thePanesOwnVariablesGoOverTheIntegrations() {
        var config = config
        config.environment = ["TERM": "xterm-256color"]
        let request = TerminalServer.request(running: "/bin/zsh", for: config, labels: [:], on: remote, thisMac: nil)

        XCTAssertEqual(request.environment["TERM"], "xterm-256color")
    }

    func test_thisMacFallsBackToTheAppsOwnIntegrationWhenItsServerReportsNone() {
        let reported = ServerMachineFacts(home: "/Users/nobody", shell: ["/bin/zsh", "-l"], integration: nil)

        let machine = MachineFacts.thisMac(reported: reported)

        XCTAssertEqual(machine.home, "/Users/nobody")
        XCTAssertEqual(machine.integration, TerminalKitResources.ghosttyResourcesPath)
        let fromApp = MachineFacts.thisMac(
            reported: ServerMachineFacts(home: nil, shell: nil, integration: "/a/ghostty"))
        XCTAssertEqual(fromApp.integration, "/a/ghostty")
        XCTAssertEqual(fromApp.home, NSHomeDirectory())
    }
}

@Suite(.leakChecked)
@MainActor
struct TerminalServerStartPolicyTests {
    @Test func aServerOnlyLaunchRefusesADirectSurface() async {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let surface = UnservedSurface()
        surface.delegate = surface
        let config = TerminalSurfaceConfig(command: "/bin/sh")

        server.start(surface, config, labels: [:], requiresServer: true)

        #expect(surface.failedToStart)
        #expect(!surface.isStarted)
        let address = await server.launchedAddress(of: surface)
        #expect(address == nil)

        let ordinary = UnservedSurface()
        server.start(ordinary, config, labels: [:])
        #expect(ordinary.isStarted)
    }
}

private final class StatusRecordingDelegate: TerminalSurfaceDelegate {
    var statuses: [TerminalProgramStatus?] = []
    var finishedCommands: [TerminalCommandResult] = []
    var labels: [[String: String]] = []

    func surface(_ surface: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        statuses.append(status)
    }

    func surface(_ surface: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
        finishedCommands.append(result)
    }

    func surface(_ surface: TerminalSurface, labelsDidChange labels: [String: String]) {
        self.labels.append(labels)
    }
}

@Suite(.leakChecked)
@MainActor
struct TerminalServerReattachStatusTests {
    private let noServer = URL(fileURLWithPath: "/usr/bin/false")

    init() {
        _ = NSApplication.shared
    }

    @Test func aReattachedPaneReceivesTheServersKnownProgramStatusBeforeAttaching() async {
        let server = TerminalServer(executable: noServer, session: nil)
        server.statusChanged(
            "t7",
            ServerProgramStatus(report: .init(state: "idle", app: "claude-code", message: "Waiting"), turn: 1))
        let surface = GhosttySurface { _, _, _ in nil }
        let delegate = StatusRecordingDelegate()
        surface.delegate = delegate

        server.reattach(surface, to: "t7", TerminalSurfaceConfig(), labels: ["zen.pane": "7"])
        server.close()
        await Task.yield()

        #expect(
            delegate.statuses == [
                TerminalProgramStatus(state: .idle, app: "claude-code", message: "Waiting")
            ])
    }

    @Test func aTerminalsChangedLabels_reachOnlyThePaneThatShowsIt() async {
        let server = TerminalServer(executable: noServer, session: nil)
        let surface = GhosttySurface { _, _, _ in nil }
        let delegate = StatusRecordingDelegate()
        surface.delegate = delegate
        server.reattach(surface, to: "air/t7", TerminalSurfaceConfig(machine: "air"), labels: ["zen.pane": "7"])

        server.labelsChanged("t7", ["zen.name": "here"])
        server.labelsChanged("air/t7", ["zen.name": "there"])
        server.close()
        await Task.yield()

        #expect(delegate.labels == [["zen.name": "there"]])
    }

    @Test func anUnattachedPaneReceivesProgramStatusUpdatesUntilItsStreamComesUp() async {
        let server = TerminalServer(executable: noServer, session: nil)
        let surface = GhosttySurface { _, _, _ in nil }
        let delegate = StatusRecordingDelegate()
        surface.delegate = delegate

        server.reattach(surface, to: "air/t7", TerminalSurfaceConfig(machine: "air"), labels: ["zen.pane": "7"])
        #expect(delegate.statuses.isEmpty)

        server.statusChanged(
            "air/t7",
            ServerProgramStatus(report: .init(state: "working", app: "claude-code"), turn: 0))
        #expect(delegate.statuses == [TerminalProgramStatus(state: .working, app: "claude-code")])

        server.statusChanged("air/t7", nil)
        server.foregroundChanged(
            "air/t7", TerminalForeground(pid: 42, name: "zsh", argv: ["-zsh"], shell: true))
        server.close()
        await Task.yield()

        #expect(delegate.finishedCommands == [TerminalCommandResult(exitCode: 0, duration: 0)])
    }

    @Test func aPaneWithABoundStreamLeavesStatusUpdatesToItsByteStream() async throws {
        let server = TerminalServer(executable: noServer, session: nil)
        let surface = GhosttySurface { _, _, _ in nil }
        let delegate = StatusRecordingDelegate()
        surface.delegate = delegate

        server.reattach(surface, to: "t7", TerminalSurfaceConfig(), labels: ["zen.pane": "7"])
        let link = try #require(server.links[ObjectIdentifier(surface)])
        let bound = ServerAttachment(
            connection: server.connection, address: "t7", columns: 80, rows: 24, display: nil, shown: true,
            onEvent: { _ in })
        _ = bound.bind(1, program: nil, announce: false)
        _ = link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt())

        server.statusChanged(
            "t7",
            ServerProgramStatus(report: .init(state: "working", app: "claude-code"), turn: 0))
        server.close()
        await Task.yield()

        #expect(delegate.statuses.isEmpty)
    }

    @Test func aStaleListingSnapshotDoesNotOverwriteNewerWatchStatusOrForeground() async throws {
        let server = TerminalServer(executable: noServer, session: nil)
        let staleJSON = Data(
            """
            {"address":"t7","state":"live","argv":["/bin/zsh"],"cwd":"/tmp","labels":{},"cols":80,"rows":24,"turn":1,
             "status":{"state":"idle","app":"claude-code"},
             "foreground":{"pid":99,"name":"claude","argv":["claude"],"cwd":"/tmp","shell":false}}
            """.utf8)
        let stale = try JSONDecoder().decode(ServerTerminal.self, from: staleJSON)
        let surface = GhosttySurface { _, _, _ in nil }
        let delegate = StatusRecordingDelegate()
        surface.delegate = delegate

        server.reattach(surface, to: "t7", TerminalSurfaceConfig(), labels: ["zen.pane": "7"])
        server.statusChanged("t7", nil, fromWatch: true)
        server.foregroundChanged(
            "t7", TerminalForeground(pid: 42, name: "zsh", argv: ["-zsh"], shell: true), fromWatch: true)
        server.noteLiveTerminal(stale, at: "t7", ifWatchUnchangedSince: 0)
        server.close()
        await Task.yield()

        #expect(server.programStatuses["t7"] == nil)
        #expect(delegate.statuses.isEmpty)
    }
}
