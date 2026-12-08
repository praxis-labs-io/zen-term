import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerDocumentEventTests {
    @Test func aWriteReachesTheDocumentHandlerWithItsNameAndVersion() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        let server = root.terminalServer()
        var changes: [DocumentChange] = []
        var watching = false
        server.onDocumentChanged = { changes.append($0) }
        server.onTerminalsAppeared = { watching = true }
        let blank = try await server.loadDocument(named: "layout")
        await waitUntil("the watch to subscribe", timeout: .seconds(5)) { watching }

        let written = try await server.saveDocument(named: "layout", json: Data("{}".utf8), version: blank.version)

        await waitUntil("the doc event", timeout: .seconds(5)) { !changes.isEmpty }
        #expect(changes == [DocumentChange(name: "layout", machine: nil, version: written)])
    }
}
