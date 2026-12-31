import ControlProtocol
import XCTest

final class ControlRequestTests: XCTestCase {
    private func decode(_ line: String) -> Result<ControlRequest, ControlRequest.Rejection> {
        ControlRequest.decode(Data(line.utf8))
    }

    private func rejection(_ line: String) -> ControlRequest.Rejection? {
        guard case .failure(let rejection) = decode(line) else { return nil }
        return rejection
    }

    func test_decodesAWellFormedRequest() {
        XCTAssertEqual(
            try decode(#"{"v":1,"id":7,"cmd":"view","caller":{"pane":31}}"#).get(),
            ControlRequest(id: 7, cmd: .view, caller: ControlCaller(pane: 31)))
    }

    func test_theCallerCarriesItsFolder() {
        XCTAssertEqual(
            try decode(#"{"v":1,"id":7,"cmd":"pane.focus","caller":{"pane":31,"cwd":"/w/app"}}"#).get().caller,
            ControlCaller(pane: 31, cwd: "/w/app"))
    }

    func test_decodesWithATrailingNewlineAndUnknownFields() {
        XCTAssertEqual(
            try decode("{\"v\":1,\"id\":2,\"cmd\":\"view\",\"args\":{\"x\":1}}\n").get(),
            ControlRequest(id: 2, cmd: .view))
    }

    func test_garbageIsABadRequestWithNoID() {
        let rejection = rejection("garbage not json")
        XCTAssertEqual(rejection?.error.code, .badRequest)
        XCTAssertNil(rejection?.id)
    }

    func test_aNonObjectIsABadRequest() {
        XCTAssertEqual(rejection("[1,2]")?.error.code, .badRequest)
    }

    func test_missingVersionIsABadRequestThatKeepsTheID() {
        let rejection = rejection(#"{"id":4,"cmd":"view"}"#)
        XCTAssertEqual(rejection?.error.code, .badRequest)
        XCTAssertEqual(rejection?.id, 4)
    }

    func test_missingIDIsABadRequest() {
        XCTAssertEqual(rejection(#"{"v":1,"cmd":"view"}"#)?.error.code, .badRequest)
    }

    func test_aStringIDIsABadRequest() {
        XCTAssertEqual(rejection(#"{"v":1,"id":"a","cmd":"view"}"#)?.error.code, .badRequest)
    }

    func test_missingCommandIsABadRequestThatKeepsTheID() {
        let rejection = rejection(#"{"v":1,"id":5}"#)
        XCTAssertEqual(rejection?.error.code, .badRequest)
        XCTAssertEqual(rejection?.id, 5)
    }

    func test_unknownCommandIsUnknownCommand() {
        let rejection = rejection(#"{"v":1,"id":6,"cmd":"tab.explode"}"#)
        XCTAssertEqual(rejection?.error.code, .unknownCommand)
        XCTAssertEqual(rejection?.id, 6)
    }

    func test_anArrangementThisVersionDoesNotHaveIsABadRequest() {
        let rejection = rejection(#"{"v":1,"id":9,"cmd":"pane.arrange","args":{"pane":5,"arrangement":"rotate"}}"#)
        XCTAssertEqual(rejection?.error.code, .badRequest)
        XCTAssertEqual(rejection?.id, 9)
    }

    func test_newerVersionIsUnsupportedAndNamesTheSpokenOne() {
        let rejection = rejection(#"{"v":2,"id":8,"cmd":"view"}"#)
        XCTAssertEqual(rejection?.error.code, .unsupportedVersion)
        XCTAssertEqual(rejection?.id, 8)
        XCTAssertTrue(rejection?.error.message.contains("version 1") == true, "\(String(describing: rejection))")
    }

    func test_encodedRequestRoundTrips() throws {
        let request = ControlRequest(id: 3, cmd: .view, caller: ControlCaller(pane: 9))
        let line = try ControlWire.line(request)
        XCTAssertEqual(line.last, 0x0A)
        XCTAssertEqual(try ControlRequest.decode(line).get(), request)
    }

    func test_decodesArgsAndIgnoresFieldsTheyDoNotTake() {
        XCTAssertEqual(
            try decode(#"{"v":1,"id":9,"cmd":"tab.select","args":{"tab":"w1.t3","focus":true,"x":1}}"#).get(),
            ControlRequest(id: 9, cmd: .tabSelect, args: ControlArgs(tab: "w1.t3", focus: true)))
    }

    func test_nullArgsAreNoArgs() {
        XCTAssertEqual(
            try decode(#"{"v":1,"id":9,"cmd":"tab.close","args":null}"#).get(), ControlRequest(id: 9, cmd: .tabClose))
    }

    func test_mistypedArgsAreABadRequestThatKeepsTheID() {
        let mistyped = rejection(#"{"v":1,"id":10,"cmd":"tab.close","args":{"force":"yes"}}"#)
        XCTAssertEqual(mistyped?.error.code, .badRequest)
        XCTAssertEqual(mistyped?.id, 10)
        XCTAssertEqual(rejection(#"{"v":1,"id":11,"cmd":"tab.close","args":[1]}"#)?.error.code, .badRequest)
    }

    func test_requestWithArgsRoundTrips() throws {
        let request = ControlRequest(
            id: 4, cmd: .workspaceOpen, args: ControlArgs(workspace: "/src/app", focus: true),
            caller: ControlCaller(pane: 2))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
    }

    func test_everyCommandHasItsWireName() {
        XCTAssertEqual(
            ControlCommand.allCases.map(\.rawValue),
            [
                "view", "workspace.open", "workspace.switch", "workspace.rename", "workspace.move",
                "workspace.close",
                "tab.select", "tab.rename", "tab.move", "tab.close", "pane.can_split", "pane.drawer", "pane.scratch",
                "pane.focus", "pane.close", "pane.place",
                "pane.snapshot", "pane.resize", "pane.move", "pane.arrange", "pane.dock",
                "page.open", "page.navigate", "page.read", "page.eval",
                "page.console", "page.wait", "page.resize", "worktree.open", "worktree.close",
                "action", "shortcut", "ssh.askpass",
            ])
    }

    func test_aMoveAndAnArrangeReadTheirWireNames() throws {
        let move = Data(#"{"v":1,"id":1,"cmd":"pane.move","args":{"pane":7,"toward":"left"}}"#.utf8)
        XCTAssertEqual(try ControlRequest.decode(move).get().args, ControlArgs(pane: 7, toward: .left))
        let arrange = Data(#"{"v":1,"id":2,"cmd":"pane.arrange","args":{"pane":7,"arrangement":"equalize_all"}}"#.utf8)
        XCTAssertEqual(try ControlRequest.decode(arrange).get().args, ControlArgs(pane: 7, arrangement: .equalizeAll))
        XCTAssertEqual(
            rejection(#"{"v":1,"id":3,"cmd":"pane.move","args":{"toward":"sideways"}}"#)?.error.code, .badRequest)
    }

    func test_auxiliaryPaneRequestsRoundTrip() throws {
        let drawer = ControlRequest(
            id: 7, cmd: .paneDrawer,
            args: ControlArgs(tab: "w1.t3", focus: true, edge: .bottom, cwd: "/tmp", command: "echo ready"))
        let scratch = ControlRequest(id: 8, cmd: .paneScratch, args: ControlArgs(workspace: "Work"))
        for request in [drawer, scratch] {
            XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
        }
        XCTAssertEqual(
            rejection(#"{"v":1,"id":9,"cmd":"pane.drawer","args":{"edge":"down"}}"#)?.error.code, .badRequest)
    }

    func test_aReadThatAsksForLinksRoundTrips() throws {
        let request = ControlRequest(id: 7, cmd: .pageRead, args: ControlArgs(pane: 55, links: true))
        XCTAssertTrue(String(decoding: try ControlWire.line(request), as: UTF8.self).contains(#""links":true"#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
    }

    func test_aSnapshotOfAnElementRoundTrips() throws {
        let request = ControlRequest(id: 7, cmd: .paneSnapshot, args: ControlArgs(pane: 55, selector: "#guides"))
        XCTAssertTrue(
            String(decoding: try ControlWire.line(request), as: UTF8.self).contains(##""selector":"#guides""##))
        let eval = ControlRequest(id: 8, cmd: .pageEval, args: ControlArgs(pane: 55, script: "", animate: true))
        XCTAssertTrue(String(decoding: try ControlWire.line(eval), as: UTF8.self).contains(#""animate":true"#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
    }

    func test_aLoadThatWaitsForTextSendsWaitForInSnakeCase() throws {
        let request = ControlRequest(id: 8, cmd: .pageOpen, args: ControlArgs(address: "localhost", waitFor: "Ready"))
        XCTAssertTrue(String(decoding: try ControlWire.line(request), as: UTF8.self).contains(#""wait_for":"Ready""#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
    }

    func test_aPageOpenWithOutliveParentRoundTripsInSnakeCase() throws {
        let request = ControlRequest(
            id: 8, cmd: .pageOpen, args: ControlArgs(address: "localhost", outliveParent: true))
        let wire = try ControlWire.line(request)
        XCTAssertTrue(String(decoding: wire, as: UTF8.self).contains(#""outlive_parent":true"#))
        XCTAssertEqual(try ControlRequest.decode(wire).get(), request)

        let plain = ControlRequest(id: 9, cmd: .pageOpen, args: ControlArgs(address: "localhost"))
        XCTAssertFalse(String(decoding: try ControlWire.line(plain), as: UTF8.self).contains("outlive_parent"))
        XCTAssertEqual(
            rejection(#"{"v":1,"id":10,"cmd":"page.open","args":{"address":"localhost","outlive_parent":"yes"}}"#)?
                .error.code, .badRequest)
    }

    func test_aConsoleReadSendsAfter() throws {
        let request = ControlRequest(id: 9, cmd: .pageConsole, args: ControlArgs(pane: 55, after: 12))
        XCTAssertTrue(String(decoding: try ControlWire.line(request), as: UTF8.self).contains(#""after":12"#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
    }

    func test_paneArgsRoundTripAndAnUnknownDirectionIsABadRequest() throws {
        let request = ControlRequest(
            id: 5, cmd: .paneCanSplit, args: ControlArgs(pane: 31, dir: .down, text: "x", enter: true, lines: 3))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(request)).get(), request)
        let line = Data(#"{"v":1,"id":6,"cmd":"pane.can_split","args":{"dir":"left"}}"#.utf8)
        guard case .failure(let rejection) = ControlRequest.decode(line) else { return XCTFail("decoded a left split") }
        XCTAssertEqual(rejection.error.code, .badRequest)
    }

    func test_aPaneIsAddressedByAnIntegerTokenOrAName_andAStringOfDigitsIsAToken() throws {
        func pane(_ json: String) throws -> ControlAddress.Pane? {
            try decode(#"{"v":1,"id":1,"cmd":"pane.focus","args":{"pane":"# + json + "}}").get().args.pane
        }
        XCTAssertEqual(try pane("31"), .token(31))
        XCTAssertEqual(try pane(#""31""#), .token(31))
        XCTAssertEqual(try pane(#""review""#), .name("review"))
        XCTAssertEqual(try pane(#""31b""#), .name("31b"))
        XCTAssertEqual(rejection(#"{"v":1,"id":1,"cmd":"pane.focus","args":{"pane":true}}"#)?.error.code, .badRequest)

        let named = ControlRequest(id: 2, cmd: .paneClose, args: ControlArgs(pane: .name("review")))
        XCTAssertTrue(String(decoding: try ControlWire.line(named), as: UTF8.self).contains(#""pane":"review""#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(named)).get(), named)
    }

    func test_aPaneNameCannotReadAsATokenOrBeBlank() {
        XCTAssertTrue(ControlAddress.Pane.isValidName("review"))
        XCTAssertTrue(ControlAddress.Pane.isValidName("review 2"))
        XCTAssertFalse(ControlAddress.Pane.isValidName("42"))
        XCTAssertFalse(ControlAddress.Pane.isValidName(""))
        XCTAssertFalse(ControlAddress.Pane.isValidName("  "))
    }

    func test_aPaneNameWithLineBreaks_isValidAndReadsOnOneLine_unlessNothingIsLeft() throws {
        XCTAssertTrue(ControlAddress.Pane.isValidName("re\nview"))
        XCTAssertFalse(ControlAddress.Pane.isValidName("\u{1B}\n"))
        XCTAssertEqual(ControlAddress.Pane("re\r\n\u{1B}view"), .name("re view"))
        let sent = try JSONDecoder().decode(ControlAddress.Pane.self, from: Data(#""re\nview""#.utf8))
        XCTAssertEqual(sent, .name("re view"))
        XCTAssertEqual(ControlAddress.Pane("👩‍💻 نمی‌خواهم"), .name("👩‍💻 نمی‌خواهم"))
    }

    func test_aWorkspaceTitleWithLineBreaks_namesTheWorkspaceStoredOnOneLine() {
        let address = ControlAddress.Workspace("my\napp")

        XCTAssertTrue(address.names(title: "my app", folder: "/src"))
        XCTAssertTrue(address.names(title: "my\napp", folder: "/src"), "a folder's own name kept its break")
        XCTAssertFalse(address.names(title: "myapp", folder: "/src"))
    }
}
