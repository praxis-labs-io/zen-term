import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// `zen pane send` goes through the server, which holds it for a draft typed on any viewer, one another Mac's server
// relays included.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerPaneSendTests: ServerSuite {
    private func screen(_ address: String) async throws -> String {
        try await connection.read(address, lines: 0)
    }

    @Test func aSendIntoAnAgentWhileAnotherViewerTypesADraft_isQueued_andGoesInAfterTheDraft() async throws {
        let agent = #"printf '\033]7501;state=idle\033\\'; exec cat"#
        let terminal = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", agent], cwd: "/tmp", labels: ["owner": "zen-1169-tests"], columns: 80,
                rows: 24))
        await waitUntil("the agent's status", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(terminal.address).status) != nil
        }
        let thisMac = try await connection.attach(terminal.address, columns: 80, rows: 24) { _ in }
        defer { thisMac.detach() }
        let otherViewer = root.connection()
        try await otherViewer.connect()
        defer { otherViewer.close() }
        let otherMac = try await otherViewer.attach(terminal.address, columns: 80, rows: 24) { _ in }
        defer { otherMac.detach() }

        otherMac.write(Data("half typed".utf8))
        await waitUntil("the draft on screen", timeout: Self.serverTimeout) {
            (try? await self.screen(terminal.address))?.contains("half typed") == true
        }
        var request = TerminalSendRequest(text: "from a helper", enter: true)
        request.queue = true
        let sent = try await connection.send(request, to: terminal.address)

        #expect(sent.queued)
        #expect(try await screen(terminal.address).contains("from a helper") == false)
        otherMac.write(Data(" and sent\r".utf8))
        await waitUntil("the send after the draft", timeout: Self.serverTimeout) {
            (try? await self.screen(terminal.address))?.contains("from a helper") == true
        }
        let text = try await screen(terminal.address)
        let draft = try #require(text.range(of: "half typed and sent"))
        let message = try #require(text.range(of: "from a helper"))
        #expect(draft.upperBound <= message.lowerBound, Comment(rawValue: text))
    }

    @Test func aDraftTypedFromAnotherMacThroughItsServer_holdsASendFromTheAgentsOwnMac() async throws {
        let air = try TestServerRoot()
        defer { air.end() }
        let line = try StandInLine(air)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "air"]) == 0)
        let airConnection = air.connection()
        try await airConnection.connect()
        defer { airConnection.close() }
        let agent = #"printf '\033]7501;state=idle\033\\'; exec cat"#
        var run = TerminalRunRequest(
            argv: ["/bin/sh", "-c", agent], cwd: air.scratch.path, labels: ["owner": "zen-1169-tests"], columns: 80,
            rows: 24)
        run.on = "air"
        let relayed = try await connection.run(run).address
        let onAir = try #require(relayed.split(separator: "/").last.map(String.init))
        await waitUntil("the agent's status", timeout: Self.serverTimeout) {
            (try? await airConnection.terminal(onAir).status) != nil
        }
        let workMac = try await connection.attach(relayed, columns: 80, rows: 24) { _ in }
        defer { workMac.detach() }
        let screen = { try await airConnection.read(onAir, lines: 0) }

        workMac.write(Data("half typed".utf8))
        await waitUntil("the draft on the Air's screen", timeout: Self.serverTimeout) {
            (try? await screen())?.contains("half typed") == true
        }
        var request = TerminalSendRequest(text: "from a helper", enter: true)
        request.queue = true
        let sent = try await airConnection.send(request, to: onAir)

        #expect(sent.queued)
        #expect(try await screen().contains("from a helper") == false)
        workMac.write(Data(" and sent\r".utf8))
        await waitUntil("the send after the draft", timeout: Self.serverTimeout) {
            (try? await screen())?.contains("from a helper") == true
        }
        let text = try await screen()
        let draft = try #require(text.range(of: "half typed and sent"))
        let message = try #require(text.range(of: "from a helper"))
        #expect(draft.upperBound <= message.lowerBound, Comment(rawValue: text))
    }
}
