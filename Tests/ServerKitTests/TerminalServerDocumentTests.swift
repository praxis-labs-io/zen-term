import Foundation
import ServerTestSupport
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ServerKit

@MainActor
@Suite(.serialized, ServerSuite.serverBuilt, .testServer)
final class TerminalServerDocumentTests: ServerSuite {
    private lazy var server = root.terminalServer()

    @Test func aSavedDocumentLoadsBackAtTheVersionItsWriteReturned_andEachWriteReachesTheDocumentHandler() async throws
    {
        var changes: [DocumentChange] = []
        var watching = false
        server.onDocumentChanged = { changes.append($0) }
        server.onTerminalsAppeared = { watching = true }
        let blank = try await server.loadDocument(named: "layout")
        #expect(blank == StoredDocument(json: nil, version: 0))
        await waitUntil("the watch to subscribe", timeout: .seconds(5)) { watching }
        let layout = Data(#"{"schema":1,"workspaces":[]}"#.utf8)

        let first = try await server.saveDocument(named: "layout", json: layout, version: blank.version)
        let second = try await server.saveDocument(named: "layout", json: layout, version: first)

        let read = try await server.loadDocument(named: "layout")
        #expect(read.version == second)
        #expect(second == 2)
        await waitUntil("both doc events", timeout: .seconds(5)) { changes.count == 2 }
        #expect(changes == [first, second].map { DocumentChange(name: "layout", machine: nil, version: $0) })
        #expect(
            try JSONSerialization.jsonObject(with: #require(read.json)) as? NSDictionary
                == JSONSerialization.jsonObject(with: layout) as? NSDictionary)
    }

    @Test func aWriteOverAnotherWritersVersionThrowsConflict_andAMachineTheServerNeverAddedIsRefused() async throws {
        let first = try await server.saveDocument(named: "layout", json: Data(#"{"by":"app"}"#.utf8), version: 0)
        let theirs = try await connection.setDocument(
            named: "layout", json: Data(#"{"by":"other"}"#.utf8), version: first)

        do {
            _ = try await server.saveDocument(named: "layout", json: Data(#"{"by":"app"}"#.utf8), version: first)
            Issue.record("the write over another writer's version went through")
        } catch let conflict as DocumentConflict {
            #expect(conflict == DocumentConflict(name: "layout", machine: nil))
        }

        let stored = try await connection.document(named: "layout")
        #expect(stored.version == theirs)
        #expect(try JSONSerialization.jsonObject(with: #require(stored.json)) as? NSDictionary == ["by": "other"])
        for attempt in [
            { _ = try await self.server.loadDocument(named: "layout", on: "air") },
            { _ = try await self.server.saveDocument(named: "layout", json: Data("{}".utf8), version: 0, on: "air") },
        ] {
            do {
                try await attempt()
                Issue.record("the server read or wrote this machine's document for on: air")
            } catch ServerError.refused(let kind, _, _) {
                #expect(kind == "machine_unknown")
            }
        }
        let here = try await connection.document(named: "layout")
        #expect(here.version == theirs)
    }
}
