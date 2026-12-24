import ControlProtocol
import XCTest

final class PageWireTests: XCTestCase {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func test_pageArgsTakeTheirWireNames() throws {
        let request = try ControlRequest.decode(
            Data(
                #"{"v":1,"id":3,"cmd":"page.navigate","args":{"pane":41,"address":"localhost:3000","navigation":"back","new_tab":true}}"#
                    .utf8)
        ).get()

        XCTAssertEqual(request.cmd, .pageNavigate)
        XCTAssertEqual(request.args.address, "localhost:3000")
        XCTAssertEqual(request.args.navigation, .back)
        XCTAssertEqual(request.args.newTab, true)
    }

    func test_aPageTakesADrawerAndForce() throws {
        let request = try ControlRequest.decode(
            Data(
                #"{"v":1,"id":3,"cmd":"page.open","args":{"address":"localhost:3000","drawer":"right","force":true}}"#
                    .utf8)
        ).get()

        XCTAssertEqual(request.args.drawer, .right)
        XCTAssertEqual(request.args.force, true)
        XCTAssertNil(request.args.edge)
    }

    func test_aPageAnswersItsPaneURLAndTitle_andOnlyTheFieldsItHas() throws {
        XCTAssertEqual(
            text(try ControlWire.line(PageResult(pane: 41, url: "http://localhost:3000/", title: "App"))),
            #"{"pane":41,"title":"App","url":"http://localhost:3000/"}"# + "\n")
        let read = PageResult(pane: 41, url: nil, title: "", error: "Not found.", text: "Hi")
        XCTAssertEqual(
            try JSONDecoder().decode(PageResult.self, from: try ControlWire.line(read)), read)
    }

    func test_aPageListsItsKindAndURL() throws {
        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "App", cwd: nil, busy: false, agent: nil, kind: "page",
            url: "http://localhost:3000/")

        let line = text(try ControlWire.line(pane))

        XCTAssertTrue(line.contains(#""kind":"page""#), line)
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: Data(line.utf8)), pane)
    }

    func test_aPagesFile_survivesTheWireAndEveryCopy() throws {
        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "Spec", cwd: nil, busy: false, agent: nil, kind: "page",
            url: "http://127.0.0.1:4555/tok/spec.md", file: "/src/app/spec.md")

        let line = try ControlWire.line(pane)

        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: line).file, "/src/app/spec.md")
        XCTAssertEqual(
            pane.overlaying(token: 42, process: nil, name: nil, parent: nil, parentAddress: nil).file,
            "/src/app/spec.md")
        XCTAssertEqual(pane.carrying(firstTask: nil).file, "/src/app/spec.md")
        XCTAssertEqual(pane.placing(bounds: nil, boundsIn: nil).file, "/src/app/spec.md")
        XCTAssertEqual(pane.carrying(canvas: nil).file, "/src/app/spec.md")
    }

    func test_pageWaitWithoutURLDecodesAndWaitResultCarriesJSONValue() throws {
        let request = try ControlRequest.decode(
            Data(#"{"v":1,"id":4,"cmd":"page.wait","args":{"pane":41,"timeout":30}}"#.utf8)
        ).get()
        XCTAssertEqual(request.cmd, .pageWait)
        XCTAssertEqual(request.args.pane, .token(41))
        XCTAssertNil(request.args.url)
        XCTAssertEqual(request.args.timeout, 30)

        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, kind: "page",
            url: "http://127.0.0.1:4555/tok/index.html")
        let choice = WaitResult(reason: .message, value: .object(["choice": .string("b")]), pane: pane)
        let choiceLine = try ControlWire.line(choice)
        XCTAssertTrue(text(choiceLine).contains(#""value":{"choice":"b"}"#), text(choiceLine))
        XCTAssertEqual(try JSONDecoder().decode(WaitResult.self, from: choiceLine), choice)

        let nullValue = WaitResult(reason: .message, value: .null, pane: pane)
        let nullLine = try ControlWire.line(nullValue)
        XCTAssertTrue(text(nullLine).contains(#""value":null"#), text(nullLine))
        XCTAssertEqual(try JSONDecoder().decode(WaitResult.self, from: nullLine), nullValue)

        let timedOut = WaitResult(reason: .timeout, pane: pane)
        let timedOutLine = try ControlWire.line(timedOut)
        XCTAssertFalse(text(timedOutLine).contains(#""value""#), text(timedOutLine))
        XCTAssertEqual(try JSONDecoder().decode(WaitResult.self, from: timedOutLine), timedOut)
    }
}
