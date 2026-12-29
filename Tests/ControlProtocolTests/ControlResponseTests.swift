import ControlProtocol
import XCTest

final class ControlResponseTests: XCTestCase {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func test_successLineIsOneLineCarryingVersionIDAndResult() throws {
        let line = try HelloResult(app: "1.2.3").responseLine(id: 4)
        XCTAssertEqual(
            text(line), "{\"id\":4,\"ok\":true,\"result\":{\"app\":\"1.2.3\",\"protocol\":1},\"v\":1}\n")
    }

    func test_errorLineCarriesTheWireCode() throws {
        let line = try ControlError(.unknownCommand, "There is no command named x.").responseLine(id: 2)
        XCTAssertEqual(
            text(line),
            "{\"error\":{\"code\":\"unknown_command\",\"message\":\"There is no command named x.\"},"
                + "\"id\":2,\"ok\":false,\"v\":1}\n")
    }

    func test_errorWithNoIDSendsNull() throws {
        let line = try ControlError(.badRequest, "no").responseLine(id: nil)
        XCTAssertTrue(text(line).contains("\"id\":null"), text(line))
    }

    func test_pathsAreNotSlashEscaped() throws {
        let line = try ControlWire.line(ListResult.Worktree(name: "x", parent: "/a/b"))
        XCTAssertEqual(text(line), "{\"name\":\"x\",\"parent\":\"/a/b\"}\n")
    }

    func test_everyErrorCodeHasItsWireName() {
        XCTAssertEqual(
            ControlErrorCode.allCases.map(\.rawValue),
            [
                "bad_request", "unknown_command", "unsupported_version", "not_found", "ambiguous", "refused", "failed",
                "not_shown",
            ])
    }

    func test_listResultRoundTrips() throws {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "zen-term", folder: "/src/zen-term", configured: true,
                        worktree: .init(name: "feat-x", parent: "/src/zen"), active: true,
                        tabs: [
                            .init(
                                id: "w1.t2", title: "zsh", active: true,
                                panes: [
                                    .init(
                                        token: 31, drawer: nil, title: "vim", cwd: "/src", busy: true,
                                        agent: .init(name: "claude", state: .waiting)),
                                    .init(token: 32, drawer: .bottom, title: "", cwd: nil, busy: false, agent: nil),
                                ])
                        ])
                ])
        ])
        let line = try list.responseLine(id: 1)
        let decoded = try JSONDecoder().decode(ControlResponse<ListResult>.self, from: line)
        XCTAssertEqual(decoded.result, list)
        XCTAssertEqual(decoded.id, 1)
        XCTAssertTrue(decoded.ok)
    }

    func test_sizesEncodeWithSnakeKeys_andAreAbsentWhenUnknown() throws {
        let drawn = ListResult.Pane(
            token: 31, drawer: .right, title: "", cwd: nil, busy: false, agent: nil,
            bounds: .init(x: 1522, y: 0, width: 550, height: 1180), boundsIn: .window,
            canvas: .init(width: 2072, height: 1180))
        let tab = ListResult.Tab(
            id: "w1.t2", title: "", active: true, panes: [drawn], size: .init(width: 2072, height: 1180))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tab)) as? [String: Any])
        let pane = try XCTUnwrap((json["panes"] as? [[String: Any]])?.first)

        XCTAssertEqual(json["size"] as? [String: Double], ["width": 2072, "height": 1180])
        XCTAssertEqual(pane["bounds"] as? [String: Double], ["x": 1522, "y": 0, "width": 550, "height": 1180])
        XCTAssertEqual(pane["bounds_in"] as? String, "window")
        XCTAssertEqual(pane["canvas"] as? [String: Double], ["width": 2072, "height": 1180])
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Tab.self, from: JSONEncoder().encode(tab)), tab)

        let undrawn = ListResult.Pane(token: 31, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        let bare = String(decoding: try JSONEncoder().encode(undrawn), as: UTF8.self)
        XCTAssertFalse(bare.contains("bounds") || bare.contains("canvas"))
    }

    func test_aViewFindsThePanesTab_byAddressElseToken() {
        func pane(_ token: Int?, _ address: String?) -> ListResult.Pane {
            ListResult.Pane(token: token, address: address, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        }
        func tab(_ id: String, _ panes: [ListResult.Pane]) -> ViewResult.Tab {
            ViewResult.Tab(key: UUID(), id: id, title: "", active: true, panes: panes)
        }
        let view = ViewResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        key: UUID(), title: "", folder: "/", machine: nil, configured: false, worktree: nil,
                        active: true,
                        tabs: [tab("w1.t1", [pane(7, "t1")]), tab("w1.t2", [pane(8, "t2"), pane(9, nil)])])
                ])
        ])

        XCTAssertEqual(view.tab(holding: pane(99, "t2"))?.id, "w1.t2", "an address outranks a token")
        XCTAssertEqual(view.tab(holding: pane(9, nil))?.id, "w1.t2")
        XCTAssertNil(view.tab(holding: pane(7, "t5")))
        XCTAssertNil(view.tab(holding: pane(nil, nil)))
    }

    func test_tabAddressCarriesWindowAndTab() {
        XCTAssertEqual(ControlAddress.tab(window: 1, tab: 14), "w1.t14")
        XCTAssertEqual(ControlAddress.window(3), "w3")
    }

    func test_tabAddressReadsBack() {
        XCTAssertEqual(ControlAddress.tab("w1.t14").map { [$0.window, $0.tab] }, [1, 14])
        for malformed in ["w1", "t14", "w1.t", "1.14", "w1.t14.x", "wx.t1", ""] {
            XCTAssertNil(ControlAddress.tab(malformed), malformed)
        }
    }

    func test_workspaceAddressIsAFolderOrATitle() {
        XCTAssertEqual(ControlAddress.Workspace("/src/app"), .folder("/src/app"))
        XCTAssertEqual(ControlAddress.Workspace("ssh:devbox"), .title("ssh:devbox"), "a remote host is no address")
        XCTAssertEqual(ControlAddress.Workspace("zen-term: feat/x"), .title("zen-term: feat/x"))
    }

    func test_aPaneCarriesItsProgramAndTheAgentsOwnReport_andOmitsWhatIsUnknown() throws {
        let pane = ListResult.Pane(
            token: 34, drawer: nil, title: "claude", cwd: "/repo", busy: true,
            process: ListResult.Process(pid: 81234, program: "claude"),
            agent: ListResult.Agent(
                name: "claude", state: .waiting, status: .blocked, kind: .permission, msg: "Run make?",
                title: "Reviewing x.swift"))
        XCTAssertEqual(
            text(try pane.responseLine(id: 1)),
            #"{"id":1,"ok":true,"result":{"agent":{"kind":"permission","msg":"Run make?","name":"claude","#
                + #""state":"waiting","status":"blocked","title":"Reviewing x.swift"},"busy":true,"cwd":"/repo","#
                + #""process":{"pid":81234,"program":"claude"},"title":"claude","token":34},"v":1}"# + "\n")

        let bare = ListResult.Pane(
            token: 35, drawer: nil, title: "", cwd: nil, busy: false,
            agent: ListResult.Agent(name: nil, state: .idle))
        XCTAssertEqual(
            text(try bare.responseLine(id: 2)),
            #"{"id":2,"ok":true,"result":{"agent":{"state":"idle"},"busy":false,"title":"","token":35},"v":1}"#
                + "\n")
    }

    func test_aFloatPaneSaysSo_andAnyOtherPaneOmitsTheField() throws {
        let float = ListResult.Pane(token: 40, drawer: nil, float: true, title: "", cwd: nil, busy: false, agent: nil)
        let pane = ListResult.Pane(token: 31, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)

        XCTAssertTrue(text(try JSONEncoder().encode(float)).contains(#""float":true"#))
        XCTAssertFalse(text(try JSONEncoder().encode(pane)).contains("float"))
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: JSONEncoder().encode(float)), float)
    }

    func test_aRefusalCarriesWhatForceWouldEnd() throws {
        let pane = ListResult.Pane(token: 31, drawer: nil, title: "npm run dev", cwd: "/app", busy: true, agent: nil)
        let refusal = ControlError(
            .refused, "Closing tab w1.t3 would stop npm run dev.",
            details: .init(panes: [pane], floats: ["Scratch"], closesWindow: false))
        let line = try refusal.responseLine(id: 5)
        XCTAssertTrue(text(line).contains(#""closesWindow":false"#), text(line))
        let decoded = try JSONDecoder().decode(ControlResponse<NoPayload>.self, from: line)
        XCTAssertEqual(decoded.error, refusal)
    }

    func test_aWorktreeRefusalCarriesItsFiles_andACloseRefusalOmitsThem() throws {
        let removal = ControlError(
            .refused, "Removing feat/x loses 1 uncommitted file.",
            details: .init(panes: [], floats: [], closesWindow: false, files: ["notes.txt"], lostCommits: 0))
        let line = try removal.responseLine(id: 6)
        XCTAssertTrue(text(line).contains(#""files":["notes.txt"]"#), text(line))
        XCTAssertEqual(try JSONDecoder().decode(ControlResponse<NoPayload>.self, from: line).error, removal)

        let close = ControlError(.refused, "", details: .init(panes: [], floats: [], closesWindow: true))
        XCTAssertFalse(text(try close.responseLine(id: 7)).contains("files"))
    }

    func test_socketFileNamesMatchOnlyControlSockets() {
        XCTAssertTrue(ControlEndpoint.isSocketFileName("control.123.sock"))
        XCTAssertTrue(ControlEndpoint.isSocketFileName("control.app.sock"))
        XCTAssertTrue(ControlEndpoint.isSocketFileName("control.build-1a2b3c4d.sock"))
        XCTAssertFalse(ControlEndpoint.isSocketFileName("nav.app.sock"))
        XCTAssertFalse(ControlEndpoint.isSocketFileName("nav.123.sock"))
        XCTAssertFalse(ControlEndpoint.isSocketFileName("control..sock"))
        XCTAssertFalse(ControlEndpoint.isSocketFileName("control.123.sock.bak"))
    }

    func test_aRunResultAndARunPaneCarryTheFirstTaskInSnakeCase() throws {
        XCTAssertEqual(
            text(try ControlWire.line(PaneRunResult(pane: 34, address: "t7", firstTask: .held(.noStatus)))),
            "{\"address\":\"t7\",\"first_task\":{\"reason\":\"no_status\",\"sent\":false},\"pane\":34}\n")
        XCTAssertEqual(
            text(try ControlWire.line(PaneRunResult(pane: 34, address: "t7", firstTask: nil))),
            "{\"address\":\"t7\",\"pane\":34}\n")
        XCTAssertEqual(
            text(try ControlWire.line(FirstTask.held(.notReady))), "{\"reason\":\"not_ready\",\"sent\":false}\n")
        XCTAssertEqual(
            text(try ControlWire.line(FirstTask(sent: false, reason: .blocked, kept: true, text: "Trust?"))),
            "{\"kept\":true,\"reason\":\"blocked\",\"sent\":false,\"text\":\"Trust?\"}\n")

        let pane = ListResult.Pane(
            token: 34, drawer: nil, title: "", cwd: nil, busy: true, agent: nil, name: "review", parent: 31,
            firstTask: .delivered)
        XCTAssertEqual(
            text(try ControlWire.line(pane)),
            "{\"busy\":true,\"first_task\":{\"sent\":true},\"name\":\"review\",\"parent\":31,"
                + "\"title\":\"\",\"token\":34}\n")
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: ControlWire.line(pane)), pane)
    }

    func test_aPaneInANamedTabSaysSoInSnakeCase() throws {
        let pane = ListResult.Pane(token: 31, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, tabNamed: true)
        XCTAssertEqual(
            text(try ControlWire.line(pane)), "{\"busy\":false,\"tab_named\":true,\"title\":\"\",\"token\":31}\n")
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: ControlWire.line(pane)), pane)
    }

    func test_aSnapshotResultCarriesItsWireKeys() throws {
        let result = SnapshotResult(pane: 55, address: "t7", path: "/tmp/55-1.png", width: 1100, height: 2200, scale: 2)
        XCTAssertEqual(
            text(try ControlWire.line(result)),
            "{\"address\":\"t7\",\"capture\":\"window\",\"height\":2200,\"pane\":55,\"path\":\"/tmp/55-1.png\","
                + "\"scale\":2,\"width\":1100}\n")
        XCTAssertEqual(try JSONDecoder().decode(SnapshotResult.self, from: ControlWire.line(result)), result)
        let tokenOnly = Data(#"{"height":2200,"pane":55,"path":"/tmp/55-1.png","scale":2,"width":1100}"#.utf8)
        let decoded = try JSONDecoder().decode(SnapshotResult.self, from: tokenOnly)
        XCTAssertEqual(decoded.pane, 55)
        XCTAssertNil(decoded.address)
        XCTAssertEqual(decoded.capture, .window)
        let page = SnapshotResult(pane: 55, path: "/tmp/55-1.png", capture: .page, width: 800, height: 600, scale: 2)
        XCTAssertTrue(text(try ControlWire.line(page)).contains("\"capture\":\"page\""))
        XCTAssertEqual(try JSONDecoder().decode(SnapshotResult.self, from: ControlWire.line(page)), page)
        XCTAssertEqual(page.written(to: "/tmp/b.png").capture, .page)
    }

    func test_aReadsLinksCarryTextAndURL_andAReadWithoutThemOmitsTheField() throws {
        let read = PageResult(
            pane: 55, url: "http://localhost/", title: "App", text: "Hi",
            links: [PageResult.Link(text: "Docs", url: "http://localhost/docs")])
        XCTAssertEqual(
            text(try ControlWire.line(read)),
            "{\"links\":[{\"text\":\"Docs\",\"url\":\"http://localhost/docs\"}],\"pane\":55,"
                + "\"text\":\"Hi\",\"title\":\"App\",\"url\":\"http://localhost/\"}\n")
        XCTAssertEqual(try JSONDecoder().decode(PageResult.self, from: ControlWire.line(read)), read)
        let plain = PageResult(pane: 55, url: nil, title: "App", text: "Hi")
        XCTAssertFalse(text(try ControlWire.line(plain)).contains("links"))
    }

    func test_aLoadCarriesItsStatus_andOneWithoutAStatusOmitsTheField() throws {
        let missing = PageResult(pane: 55, url: "http://localhost/gone", title: "Gone", status: 404)
        XCTAssertEqual(
            text(try ControlWire.line(missing)),
            "{\"pane\":55,\"status\":404,\"title\":\"Gone\",\"url\":\"http://localhost/gone\"}\n")
        XCTAssertEqual(try JSONDecoder().decode(PageResult.self, from: ControlWire.line(missing)), missing)
        XCTAssertFalse(text(try ControlWire.line(PageResult(pane: 55, url: nil, title: "File"))).contains("status"))
    }

    func test_anyJSONValueRoundTrips() throws {
        let value = JSONValue.object([
            "n": .number(1.5), "s": .string("x"), "b": .bool(false), "z": .null,
            "a": .array([.number(0), .object(["deep": .array([])])]),
        ])
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)), value)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8)), .bool(true))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data("1".utf8)), .number(1))
    }

    func test_anEvalAnswerCarriesThePaneAndItsValue() throws {
        XCTAssertEqual(
            text(try ControlWire.line(PageEvalResult(pane: 55, value: .number(0)))), "{\"pane\":55,\"value\":0}\n")
        XCTAssertEqual(
            text(try ControlWire.line(PageEvalResult(pane: 55, value: .null, animated: false, error: "Covered."))),
            "{\"animated\":false,\"error\":\"Covered.\",\"pane\":55,\"value\":null}\n")
    }

    func test_aConsoleAnswerCarriesEachEntry_andOmitsAMissingSource() throws {
        let answer = PageConsoleResult(
            pane: 55,
            entries: [
                .init(seq: 3, kind: .load, text: "img did not load", source: "http://localhost/a.png"),
                .init(seq: 4, kind: .error, text: "broke"),
            ])
        XCTAssertEqual(
            text(try ControlWire.line(answer)),
            "{\"entries\":[{\"kind\":\"load\",\"seq\":3,\"source\":\"http://localhost/a.png\","
                + "\"text\":\"img did not load\"},{\"kind\":\"error\",\"seq\":4,\"text\":\"broke\"}],\"pane\":55}\n")
        XCTAssertEqual(try JSONDecoder().decode(PageConsoleResult.self, from: ControlWire.line(answer)), answer)
    }
}
