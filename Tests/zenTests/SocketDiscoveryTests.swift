import ControlProtocol
import XCTest

@testable import zen

final class SocketDiscoveryTests: XCTestCase {
    private var directory: URL!
    private var listeners: [Int32] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: "/tmp/zt-discovery-\(getpid())-\(name.hashValue & 0xFFFF)")
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for listener in listeners { close(listener) }
        listeners = []
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private func listen(_ name: String) throws -> String {
        let path = directory.appendingPathComponent(name).path
        var addr = try XCTUnwrap(UnixSocket.address(for: path))
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 4), 0)
        listeners.append(fd)
        return path
    }

    private func deadSocketFile(_ name: String) -> String {
        let path = directory.appendingPathComponent(name).path
        FileManager.default.createFile(atPath: path, contents: nil)
        return path
    }

    private func resolve(explicit: String? = nil, environment: [String: String] = [:]) -> Result<String?, ZenFailure> {
        Result { () throws(ZenFailure) in
            try SocketDiscovery.resolve(explicit: explicit, environment: environment, directory: directory)
        }
    }

    func test_usesTheOneLiveSocket_skippingDeadOnesAndOtherSockets() throws {
        let live = try listen("control.101.sock")
        _ = deadSocketFile("control.102.sock")
        _ = try listen("nav.101.sock")

        XCTAssertEqual(try resolve().get(), live)
    }

    func test_linuxFindsTheLiveSocketInTheRuntimeDirectorysZenTermFolder() throws {
        let linux = ControlEndpoint.linuxDirectory(environment: ["XDG_RUNTIME_DIR": directory.path], uid: getuid())
        try FileManager.default.createDirectory(at: linux, withIntermediateDirectories: true)
        let live = try listen("zen-term/control.app.sock")
        _ = try listen("control.101.sock")

        XCTAssertEqual(linux.path, directory.appendingPathComponent("zen-term").path)
        XCTAssertEqual(
            try SocketDiscovery.resolve(explicit: nil, environment: [:], directory: linux), live,
            "only the zen-term folder is searched")
    }

    func test_aLiveSocketAnotherUserOwnsIsSkipped() throws {
        let planted = try listen("control.101.sock")
        let own = try listen("control.202.sock")

        let path = try SocketDiscovery.resolve(
            explicit: nil, environment: [:], directory: directory, isOwn: { $0 != planted })

        XCTAssertEqual(path, own)
    }

    func test_severalLiveSockets_exitThreeListingEach() throws {
        let first = try listen("control.101.sock")
        let second = try listen("control.202.sock")

        guard case .failure(let failure) = resolve() else { return XCTFail("two instances must not pick one") }
        XCTAssertEqual(failure.exitCode, 3)
        XCTAssertTrue(failure.message.contains(first), failure.message)
        XCTAssertTrue(failure.message.contains(second), failure.message)
        XCTAssertTrue(failure.message.contains("--socket"), failure.message)
    }

    func test_noLiveSocket_findsNoInstance() {
        _ = deadSocketFile("control.102.sock")

        XCTAssertEqual(resolve(), .success(nil), "a dead socket is not an instance")
    }

    func test_aLiveInheritedSocketWinsOverTheSearchAndKeepsTheCallerPane() throws {
        let inherited = try listen("control.101.sock")
        _ = try listen("control.202.sock")
        let environment = ["ZEN_CONTROL_SOCK": inherited, "ZEN_PANE": "31"]

        let path = try XCTUnwrap(resolve(environment: environment).get())

        XCTAssertEqual(path, inherited)
        XCTAssertEqual(
            ConnectionOptions.caller(for: path, environment: environment, cwd: "/w/app"),
            ControlCaller(pane: 31, cwd: "/w/app"))
    }

    func test_aDeadInheritedSocketFallsBackToTheLiveOne_withNoCallerPane() throws {
        let stale = deadSocketFile("control.102.sock")
        let live = try listen("control.202.sock")
        let environment = ["ZEN_CONTROL_SOCK": stale, "ZEN_PANE": "31"]

        let path = try XCTUnwrap(resolve(environment: environment).get())

        XCTAssertEqual(path, live)
        XCTAssertNil(
            ConnectionOptions.caller(for: path, environment: environment),
            "the dead instance's pane token means nothing to the live one")
    }

    func test_aDeadInheritedSocketWithSeveralLiveOnes_exitsThreeListingThem() throws {
        let first = try listen("control.101.sock")
        let second = try listen("control.202.sock")

        guard case .failure(let failure) = resolve(environment: ["ZEN_CONTROL_SOCK": "/x/control.9.sock"]) else {
            return XCTFail("a dead inherited socket must not pick between two instances")
        }
        XCTAssertEqual(failure.exitCode, 3)
        XCTAssertTrue(failure.message.contains(first) && failure.message.contains(second), failure.message)
    }

    func test_aDeadInheritedSocketWithNoInstance_findsNone() {
        XCTAssertEqual(resolve(environment: ["ZEN_CONTROL_SOCK": "/x/control.9.sock"]), .success(nil))
    }

    func test_theFlagIsTakenAsGiven_evenWhenDeadAndAnInstanceIsLive() throws {
        let live = try listen("control.202.sock")

        XCTAssertEqual(
            try resolve(explicit: "/dead/flag.sock", environment: ["ZEN_CONTROL_SOCK": live]).get(), "/dead/flag.sock")
    }

    func test_theFlagNamingAnotherInstance_sendsNoCallerPane() {
        let environment = ["ZEN_CONTROL_SOCK": "/a/control.1.sock", "ZEN_PANE": "31"]
        XCTAssertNil(ConnectionOptions.caller(for: "/b/control.2.sock", environment: environment))
        XCTAssertEqual(
            ConnectionOptions.caller(for: "/a/control.1.sock", environment: environment, cwd: "/w"),
            ControlCaller(pane: 31, cwd: "/w"))
    }

    func test_aRunningAppAnswersAVerb_elseThisMachinesServerDoes() throws {
        let environment = ["HC_SESSION": "z1191"]
        guard
            case .server(let server) = try VerbRoute.pick(
                try ConnectionOptions.parse([]), environment: environment, sockets: directory)
        else { return XCTFail("with no app the server answers") }
        XCTAssertEqual(server.endpoint.session, "z1191")

        let live = try listen("control.101.sock")
        guard
            case .app(let client) = try VerbRoute.pick(
                try ConnectionOptions.parse([]), environment: environment, sockets: directory)
        else { return XCTFail("a running app answers as it does today") }
        XCTAssertEqual(client.path, live)
    }

    func test_aPaneWithSeveralAppsAndNoSocket_runsItsVerbsOnItsOwnServer_asItsTerminal() throws {
        _ = try listen("control.101.sock")
        _ = try listen("control.202.sock")
        let pane = ["HC_SESSION": "z1123", "HC_TERMINAL_ID": "t7"]

        let verbs = try ServerPaneVerbs.showing(ConnectionOptions.parse([]), environment: pane, sockets: directory)

        XCTAssertNil(verbs.app)
        XCTAssertEqual(verbs.server.endpoint.session, "z1123")
        XCTAssertEqual(verbs.server.caller, "t7")
        XCTAssertThrowsError(
            try ServerPaneVerbs.showing(ConnectionOptions.parse([]), environment: [:], sockets: directory),
            "outside a pane, zen has no server of its own to pick")
    }

    func test_anAppThatShowsNotThePane_leavesItsServerTheCaller_andOneOnAnotherSessionLeavesThePanesOwn() throws {
        let app = try listen("control.101.sock")
        let fd = listeners[listeners.count - 1]
        let view = ViewResult(windows: [], server: ViewResult.Server(executable: "/Apps/server", session: "z1123"))
        let shortcut = ShortcutResult(name: "toggle_workspace_picker", shortcut: nil)
        var stop: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&stop), 0)
        let stopped = DispatchSemaphore(value: 0)
        defer {
            _ = write(stop[1], "x", 1)
            stopped.wait()
            close(stop[0])
            close(stop[1])
        }
        DispatchQueue.global().async { [stop] in
            defer { stopped.signal() }
            while true {
                var ready = [
                    pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                    pollfd(fd: stop[0], events: Int16(POLLIN), revents: 0),
                ]
                guard poll(&ready, 2, -1) > 0, ready[1].revents == 0 else { return }
                let conn = accept(fd, nil, nil)
                guard conn >= 0 else { return }
                var line = Data()
                var byte: UInt8 = 0
                while read(conn, &byte, 1) == 1, byte != 0x0A { line.append(byte) }
                if let request = try? ControlRequest.decode(line).get() {
                    let reply =
                        request.cmd == .shortcut
                        ? try? shortcut.responseLine(id: request.id) : try? view.responseLine(id: request.id)
                    if let reply { _ = UnixSocket.writeAll(reply, to: conn) }
                }
                close(conn)
            }
        }

        let pane = ["HC_SESSION": "z1123", "HC_TERMINAL_ID": "t7"]
        let verbs = try ServerPaneVerbs.showing(ConnectionOptions.parse([]), environment: pane, sockets: directory)

        XCTAssertEqual(verbs.app?.path, app)
        XCTAssertNil(verbs.app?.caller, "the app shows no pane for t7")
        XCTAssertEqual(verbs.server.caller, "t7")
        let elsewhere = ["HC_SESSION": "z9", "HC_TERMINAL_ID": "t7"]
        let other = try ServerPaneVerbs.showing(ConnectionOptions.parse([]), environment: elsewhere, sockets: directory)
        XCTAssertNil(other.app, "an app on another session does not serve the pane's verbs")
        XCTAssertEqual(other.server.endpoint.session, "z9")
        XCTAssertEqual(other.server.caller, "t7")
        guard case .server = try VerbRoute.pick(ConnectionOptions.parse([]), environment: elsewhere, sockets: directory)
        else { return XCTFail("zen list and the close and rename verbs route the same way") }
        let chosen = try ServerPaneVerbs.showing(
            ConnectionOptions.parse(["--socket", app]), environment: elsewhere, sockets: directory)
        XCTAssertEqual(chosen.app?.path, app, "--socket picks the app")
        XCTAssertNil(chosen.server.caller, "t7 means another terminal on the app's session")

        let lookup = try ShortcutCommand.parse(["toggle_workspace_picker"])
        XCTAssertEqual(try lookup.lookup(environment: pane, directory: directory), shortcut)
        XCTAssertThrowsError(try lookup.lookup(environment: elsewhere, directory: directory)) { error in
            XCTAssertEqual((error as? ZenFailure)?.exitCode, 3)
        }
    }
}
