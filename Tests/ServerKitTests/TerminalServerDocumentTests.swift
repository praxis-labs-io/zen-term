import TerminalKit
import XCTest

@testable import ServerKit

final class TerminalServerDocumentTests: ServerTestCase {
    private var server: TerminalServer!

    override func setUp() async throws {
        try await super.setUp()
        server = await TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
    }

    @MainActor
    func test_aSavedDocumentLoadsBack() async throws {
        let blank = try await server.loadDocument(named: "layout")
        XCTAssertNil(blank)
        let layout = Data(#"{"schema":1,"workspaces":[]}"#.utf8)

        try await server.saveDocument(named: "layout", json: layout)
        try await server.saveDocument(named: "layout", json: layout)

        let read = try await server.loadDocument(named: "layout")
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: XCTUnwrap(read)) as? NSDictionary,
            try JSONSerialization.jsonObject(with: layout) as? NSDictionary)
        let stored = try await connection.document(named: "layout")
        XCTAssertEqual(stored.version, 2)
    }

    @MainActor
    func test_aWriteOverAnotherWritersVersionIsRefused_thenWrittenAgain() async throws {
        let ours = Data(#"{"by":"app"}"#.utf8)
        try await server.saveDocument(named: "layout", json: ours)
        let first = try await connection.document(named: "layout").version
        _ = try await connection.setDocument(named: "layout", json: Data(#"{"by":"other"}"#.utf8), version: first)

        do {
            _ = try await connection.setDocument(named: "layout", json: ours, version: first)
            XCTFail("the server took a write at a stale version")
        } catch ServerError.refused(let kind, _) {
            XCTAssertEqual(kind, "conflict")
        }
        try await server.saveDocument(named: "layout", json: ours)

        let stored = try await connection.document(named: "layout")
        XCTAssertEqual(stored.version, first + 2)
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: XCTUnwrap(stored.json)) as? NSDictionary, ["by": "app"])
    }
}
