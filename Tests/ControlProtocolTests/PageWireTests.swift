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

    func test_aWebPaneListsItsKindAndURL() throws {
        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "App", cwd: nil, busy: false, agent: nil, kind: "web",
            url: "http://localhost:3000/")

        let line = text(try ControlWire.line(pane))

        XCTAssertTrue(line.contains(#""kind":"web""#), line)
        XCTAssertEqual(try JSONDecoder().decode(ListResult.Pane.self, from: Data(line.utf8)), pane)
    }
}
