import ControlProtocol
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class MachineSwitchTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("zt-told-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private final class FakeServer {
        var typed: String?? = .some("desk-core")
        var failing: Set<String> = []
        var calls: [String] = []

        func call(_ method: String, _ params: [String: Any]) throws -> Data {
            calls.append(method)
            if failing.contains(method) { throw ServerError.timedOut(method: method, seconds: 1) }
            let result: Any =
                switch method {
                case "terminal.get":
                    typed.map { machine in
                        let record: [String: Any] = ["machine": machine.map { $0 as Any } ?? NSNull(), "ms": 5]
                        return ["address": params["terminal"] ?? "", "last_typed": record]
                    } ?? ["address": params["terminal"] ?? ""]
                case "server.status": ["core": ["id": "desk-core", "name": "desk"]]
                default: ["machines": [["id": "air-core", "name": "air", "state": "connected"]]]
                }
            return try JSONSerialization.data(withJSONObject: result)
        }
    }

    private func line(_ server: FakeServer, session: String = "s1") -> String? {
        MachineSwitch(call: server.call, told: ToldMachines(folder: folder)).line(terminal: "t7", session: session)
    }

    func test_aSwitchAddsOneLineAndThePromptsBetweenAddNone() {
        let server = FakeServer()
        ToldMachines(folder: folder).remember("desk-core", told: "s1")

        XCTAssertNil(line(server))
        server.typed = "air-core"
        XCTAssertEqual(
            line(server),
            "The person now types from the machine `air`, not `desk`. Open pages and give steps for `air`.")
        XCTAssertNil(line(server))
        XCTAssertNil(line(server))
        server.typed = "desk-core"
        XCTAssertEqual(
            line(server),
            "The person now types from the machine `desk`, not `air`. Open pages and give steps for `desk`.")
    }

    func test_aPromptAnotherPaneSentReadsAsNoSwitch() {
        let server = FakeServer()
        ToldMachines(folder: folder).remember("desk-core", told: "s1")

        XCTAssertNil(line(server), "a send leaves the server's last_typed on the machine the person typed from")
        XCTAssertEqual(server.calls, ["terminal.get"])
    }

    func test_aSessionWithNoRecordPrintsNothingAndStartsOne() {
        let server = FakeServer()
        server.typed = "air-core"

        XCTAssertNil(line(server))
        XCTAssertEqual(ToldMachines(folder: folder).machine(told: "s1"), "air-core")
        server.typed = "desk-core"
        XCTAssertNotNil(line(server))
    }

    func test_twoSessionsKeepTheirOwnRecord() {
        let server = FakeServer()
        let told = ToldMachines(folder: folder)
        told.remember("desk-core", told: "s1")
        told.remember("desk-core", told: "s2")
        server.typed = "air-core"

        XCTAssertNotNil(line(server, session: "s1"))
        XCTAssertEqual(told.machine(told: "s2"), "desk-core")
        XCTAssertNotNil(line(server, session: "s2"))
    }

    func test_anOldServerOrAFailedCallPrintsNothingAndKeepsTheRecord() {
        let server = FakeServer()
        let told = ToldMachines(folder: folder)
        told.remember("desk-core", told: "s1")

        server.typed = nil
        XCTAssertNil(line(server), "a server too old to report last_typed")
        server.typed = .some(nil)
        XCTAssertNil(line(server), "a relay too old to name the machine")
        server.typed = "air-core"
        server.failing = ["terminal.get"]
        XCTAssertNil(line(server))
        server.failing = ["machine.list"]
        XCTAssertNil(line(server))
        XCTAssertEqual(told.machine(told: "s1"), "desk-core")
        server.failing = []
        XCTAssertNotNil(line(server), "the next prompt names the switch the failed one missed")
    }

    func test_aMachineThisServerHasNotAddedIsASwitchToAMachineWithNoName() {
        let server = FakeServer()
        ToldMachines(folder: folder).remember("desk-core", told: "s1")
        server.typed = "far-core"

        XCTAssertEqual(
            line(server),
            "The person now types from a machine zen has no name for, not `desk`. "
                + "Ask which machine it is before you open a page or give steps.")
        XCTAssertEqual(ToldMachines(folder: folder).machine(told: "s1"), "far-core")
        server.typed = "desk-core"
        XCTAssertEqual(
            line(server), "The person now types from the machine `desk`. Open pages and give steps for `desk`.")
    }

    func test_aSessionThatStaysOnOneMachineOutlivesNewerSessions() throws {
        let told = ToldMachines(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<ToldMachines.kept {
            let old = Date(timeIntervalSinceNow: TimeInterval(index - 1000))
            XCTAssertTrue(
                FileManager.default.createFile(
                    atPath: folder.appendingPathComponent("s\(index)").path, contents: Data("desk-core".utf8),
                    attributes: [.modificationDate: old]))
        }

        XCTAssertEqual(told.machine(told: "s0"), "desk-core")
        told.remember("desk-core", told: "newest")

        XCTAssertEqual(told.machine(told: "s0"), "desk-core")
        XCTAssertNil(told.machine(told: "s1"))
    }

    func test_aSessionIdThatCouldNameAnotherPathIsRefused() {
        let told = ToldMachines(folder: folder)
        for session in ["", "../s1", "a/b", ".hidden", String(repeating: "a", count: 129)] {
            told.remember("desk-core", told: session)
            XCTAssertNil(told.machine(told: session), session)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func test_theRecordsKeepTheNewestSessions() throws {
        let told = ToldMachines(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<ToldMachines.kept {
            let old = Date(timeIntervalSinceNow: TimeInterval(index - 1000))
            XCTAssertTrue(
                FileManager.default.createFile(
                    atPath: folder.appendingPathComponent("s\(index)").path, contents: Data("desk-core".utf8),
                    attributes: [.modificationDate: old]))
        }
        told.remember("desk-core", told: "newest")

        XCTAssertNil(told.machine(told: "s0"))
        XCTAssertEqual(told.machine(told: "s1"), "desk-core")
        XCTAssertEqual(told.machine(told: "newest"), "desk-core")
    }

    func test_thePromptHookReadsTheSessionFromItsInput() {
        XCTAssertEqual(ContextCommand.session(in: Data(#"{"session_id":"abc","prompt":"hi"}"#.utf8)), "abc")
        XCTAssertNil(ContextCommand.session(in: Data("not json".utf8)))
        XCTAssertNil(ContextCommand.session(in: nil))
    }

    func test_thePromptHookOutsideAPaneOrWithNoServerPrintsNothing() {
        let input = Data(#"{"session_id":"abc"}"#.utf8)
        let told = ToldMachines(folder: folder)
        let missing = folder.appendingPathComponent("none.sock").path

        XCTAssertNil(ContextCommand.promptLine(hookInput: input, environment: [:], told: told))
        XCTAssertNil(
            ContextCommand.promptLine(
                hookInput: input, environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": missing], told: told))
        XCTAssertNil(told.machine(told: "abc"))
    }

    func test_theHookFlagsRequireClaude() {
        XCTAssertThrowsError(try Zen.parseAsRoot(["context", "--prompt-hook"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["context", "--agent", "pi", "--hook-input"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["context", "--agent", "claude", "--hook-input", "--prompt-hook"]))
        XCTAssertNoThrow(try Zen.parseAsRoot(["context", "--agent", "claude", "--prompt-hook"]))
    }

    func test_aPaneNamesTheMachineAPersonLastTypedFromByTheNameZenGivesIt() throws {
        let now = Date(timeIntervalSince1970: 1000)
        func typed(_ machine: String?) throws -> ServerTerminal {
            let record: [String: Any] = ["machine": machine.map { $0 as Any } ?? NSNull(), "ms": 958_500]
            return try ServerTerminal.fixture(["address": "t7", "last_typed": record])
        }
        let live = ServerLayout(
            terminals: [], machines: [ServerMachine(id: "air-core", name: "air", state: "connected")], documents: [],
            caller: "t7", core: "desk-core")
        let panes = ServerPanes(terminals: [], live: live, shown: nil, here: "desk")

        XCTAssertEqual(
            panes.lastTyped(try typed("air-core"), now: now), LastTyped(machine: "air", secondsAgo: 41))
        XCTAssertEqual(panes.lastTyped(try typed("desk-core"), now: now)?.machine, "desk")
        XCTAssertEqual(panes.lastTyped(try typed("far-core"), now: now), LastTyped(machine: nil, secondsAgo: 41))
        XCTAssertNil(panes.lastTyped(try typed(nil), now: now))
        XCTAssertNil(panes.lastTyped(try ServerTerminal.fixture(["address": "t7"]), now: now))
    }

    func test_paneGetPrintsTheMachineAndHowLongAgo() throws {
        let pane = ListResult.Pane(token: 31, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
            .carrying(lastTyped: LastTyped(machine: "air", secondsAgo: 41))

        XCTAssertTrue(
            String(decoding: try ControlWire.line(pane), as: UTF8.self)
                .contains(#""last_typed":{"machine":"air","seconds_ago":41}"#))
    }

    func test_theContextSaysWhenThePersonsMachineHasNoName() {
        let pane = ListResult.Pane(token: 31, address: "t7", drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
            .carrying(lastTyped: LastTyped(machine: nil, secondsAgo: 125))
        let context = AgentContext(pane: pane, machine: "desk") { _ in true }

        XCTAssertTrue(
            context.text(for: .claude).contains(
                "controls it. The person last typed into this pane 2 minutes ago, from a machine zen has no name "
                    + "for. Ask which machine it is before you open a page or give steps.\n"))
    }

    func test_theContextNamesThePersonsMachine() {
        let pane = ListResult.Pane(token: 31, address: "t7", drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
            .carrying(lastTyped: LastTyped(machine: "air", secondsAgo: 125))
        let context = AgentContext(pane: pane, machine: "desk") { _ in true }

        XCTAssertTrue(
            context.text(for: .claude).hasPrefix(
                "This session runs in ZenTerm pane t7, the user's terminal, on the machine `desk`. The `zen` CLI "
                    + "controls it. The person last typed into this pane from the machine `air`, 2 minutes ago.\n"))
        XCTAssertFalse(context.text(for: .pi, native: true).contains("air"))
    }

    func test_howLongAgoReadsInWholeUnits() {
        XCTAssertEqual(AgentContext.ago(0), "under a minute ago")
        XCTAssertEqual(AgentContext.ago(59), "under a minute ago")
        XCTAssertEqual(AgentContext.ago(60), "1 minute ago")
        XCTAssertEqual(AgentContext.ago(3599), "59 minutes ago")
        XCTAssertEqual(AgentContext.ago(7200), "2 hours ago")
        XCTAssertEqual(AgentContext.ago(86400 * 3), "3 days ago")
    }
}
