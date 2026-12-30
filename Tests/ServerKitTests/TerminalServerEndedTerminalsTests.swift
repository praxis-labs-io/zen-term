import AppKit
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct TerminalServerEndedTerminalsTests {
    init() {
        _ = NSApplication.shared
    }

    private func terminal(state: String, reason: String? = nil) throws -> ServerTerminal {
        let ended = reason.map { #","reason":"\#($0)""# } ?? ""
        let json =
            #"{"address":"air/t7","state":"\#(state)"\#(ended),"argv":[],"cwd":"/","labels":{},"cols":80,"rows":24}"#
        return try JSONDecoder().decode(ServerTerminal.self, from: Data(json.utf8))
    }

    @Test(arguments: ["exited", "killed", "holder_lost", "stopped_by_restart"])
    func aFinishedTerminalEnded_whateverTheReason(reason: String) throws {
        #expect(TerminalServer.confirmsEnd(.success(try terminal(state: "finished", reason: reason))))
    }

    @Test func aRunningTerminalAndAStateThisAppDoesNotKnowDidNotEnd() throws {
        #expect(!TerminalServer.confirmsEnd(.success(try terminal(state: "live"))))
        #expect(!TerminalServer.confirmsEnd(.success(try terminal(state: "paused"))))
    }

    @Test func onlyARemovedRecordConfirmsAnEnd_amongRefusals() {
        func refused(_ kind: String, removed: Bool = false) -> Result<ServerTerminal, Error> {
            .failure(ServerError.refused(kind: kind, message: "", removed: removed))
        }
        #expect(TerminalServer.confirmsEnd(refused("not_found", removed: true)))
        for kind in ["not_found", "unavailable", "machine_unknown", "needs_update"] {
            #expect(!TerminalServer.confirmsEnd(refused(kind)), "\(kind) was taken for an ending")
        }
        #expect(!TerminalServer.confirmsEnd(.failure(ServerError.disconnected)))
    }

    @Test func onlyAConnectedMachinesTerminalIsAskedAbout_byItsServersID() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        defer { server.close() }
        func asks(whenAirIs state: String) -> String? {
            server.machinesChanged([ServerMachine(id: "id-air", name: "air", state: state)], at: 0)
            return server.reachableAddress("id-air/t7")
        }

        #expect(asks(whenAirIs: "connected") == "id-air/t7")
        #expect(asks(whenAirIs: "unreachable") == nil)
        #expect(asks(whenAirIs: "connecting") == nil)
        #expect(server.reachableAddress("id-gone/t7") == nil)
    }

    @Test func anEndingIsReportedByItsServersID_andNotForAMachineThisAppDoesNotKnow() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        defer { server.close() }
        var ended: [String] = []
        server.onTerminalEnded = { ended.append($0) }
        server.machinesChanged([ServerMachine(id: "id-air", name: "air", state: "unreachable")], at: 0)

        server.terminalEnded("air/t7")
        server.terminalEnded("desk/t7")

        #expect(ended == ["id-air/t7"])
    }
    @Test func closingAPaneEndsItsTerminal_whileItsMachineIsOutOfReach_andDetachingOneDoesNot() async throws {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        var ended: [String] = []
        server.onTerminalEnded = { ended.append($0) }
        server.machinesChanged([ServerMachine(id: "id-air", name: "air", state: "unreachable")], at: 0)
        let closed = GhosttySurface { _, _, _ in nil }
        let detached = GhosttySurface { _, _, _ in nil }
        server.reattach(closed, to: "air/t7", TerminalSurfaceConfig(machine: "air"), labels: ["zen.pane": "7"])
        server.reattach(detached, to: "air/t8", TerminalSurfaceConfig(machine: "air"), labels: ["zen.pane": "8"])
        let closedLink = try #require(server.links[ObjectIdentifier(closed)])
        let detachedLink = try #require(server.links[ObjectIdentifier(detached)])

        server.detach([detached])
        server.terminated(detachedLink, by: .user)
        #expect(ended.isEmpty, "a pane that moved to another app closed its pages")
        server.terminated(closedLink, by: .user)
        #expect(ended == ["id-air/t7"])

        server.close()
        await Task.yield()
    }

    @Test func aPersistentAddressNamesThePaneThatReattachedToIt_byItsNewToken() async {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        server.machinesChanged([ServerMachine(id: "id-air", name: "air", state: "connected")], at: 0)
        #expect(server.paneToken(showing: "id-air/t7") == nil)

        let surface = GhosttySurface { _, _, _ in nil }
        server.reattach(surface, to: "air/t7", TerminalSurfaceConfig(machine: "air"), labels: ["zen.pane": "15"])

        #expect(server.paneToken(showing: "id-air/t7") == 15)
        #expect(server.paneToken(showing: "id-air/t8") == nil)
        #expect(server.paneToken(showing: "id-desk/t7") == nil)
        server.close()
        await Task.yield()
    }
}
