import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ServerKit

final class TerminalServerDocumentTests: ServerTestCase {
    private var server: TerminalServer!

    override func setUp() async throws {
        try await super.setUp()
        server = await root.terminalServer()
    }

    @MainActor
    func test_aSavedDocumentLoadsBackAtItsVersion_eachWriteIsHeard_andAnUnknownMachineIsRefused() async throws {
        var changes: [DocumentChange] = []
        var watching = false
        server.onDocumentChanged = { changes.append($0) }
        server.onTerminalsAppeared = { watching = true }
        let blank = try await server.loadDocument(named: "layout")
        XCTAssertEqual(blank, StoredDocument(json: nil, version: 0))
        await waitUntil("the watch to subscribe", timeout: .seconds(5)) { watching }
        let layout = Data(#"{"schema":1,"workspaces":[]}"#.utf8)

        let first = try await server.saveDocument(named: "layout", json: layout, version: blank.version)
        let second = try await server.saveDocument(named: "layout", json: layout, version: first)

        let read = try await server.loadDocument(named: "layout")
        XCTAssertEqual(read.version, second)
        XCTAssertEqual(second, 2)
        await waitUntil("both doc events", timeout: .seconds(5)) { changes.count == 2 }
        XCTAssertEqual(
            changes, [first, second].map { DocumentChange(name: "layout", machine: nil, version: $0) })
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: XCTUnwrap(read.json)) as? NSDictionary,
            try JSONSerialization.jsonObject(with: layout) as? NSDictionary)
        for attempt in [
            { _ = try await self.server.loadDocument(named: "layout", on: "air") },
            { _ = try await self.server.saveDocument(named: "layout", json: Data("{}".utf8), version: 0, on: "air") },
        ] {
            do {
                try await attempt()
                XCTFail("the server read or wrote this machine's document for on: air")
            } catch ServerError.refused(let kind, _, _) {
                XCTAssertEqual(kind, "machine_unknown")
            }
        }
        let here = try await server.loadDocument(named: "layout")
        XCTAssertEqual(here, read, "a write refused for on: air changed this machine's document")
    }
}
