import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit

@Suite(.leakChecked)
struct ServerSnapshotTests {
    private func terminal(_ address: String, state: String = "live", reason: String? = nil) -> String {
        let ended = reason.map { #","reason":"\#($0)""# } ?? ""
        return
            #"{"address":"\#(address)","state":"\#(state)"\#(ended),"argv":[],"cwd":"/w","labels":{},"cols":80,"rows":24}"#
    }

    private func machine(_ id: String, _ name: String, _ state: String) -> String {
        #"{"id":"\#(id)","name":"\#(name)","target":"\#(name)","host":"\#(name)","state":"\#(state)"}"#
    }

    @Test func decodesLiveAndFinishedTerminalsAndMachinesFromEventSnapshot() throws {
        let json = """
            {"seq":7,"channel":1,"terminals":[\(terminal("t1")),\(terminal("t2", state: "finished", reason: "exited")),\(terminal("air/t3"))],"machines":[\(machine("1", "air", "connecting")),\(machine("2", "pro", "unreachable"))]}
            """

        let snapshot = try ServerSnapshot.decode(from: Data(json.utf8))

        #expect(snapshot.terminals.map(\.address) == ["t1", "t2", "air/t3"])
        #expect(snapshot.terminals.filter(\.isLive).map(\.address) == ["t1", "air/t3"])
        #expect(snapshot.terminals.filter(\.endedForGood).map(\.address) == ["t2"])
        #expect(snapshot.machines?.map { "\($0.name)=\($0.state)" } == ["air=connecting", "pro=unreachable"])
    }

    @Test func readsNamesAndTitlesOnOneLine_andLeavesOtherLabels() throws {
        let json = #"""
            {"address":"t1","name":"a\nb","state":"live","argv":[],"cwd":"/w","cols":80,"rows":24,"title":"c\u2028d",
            "labels":{"zen.name":"re\nview","zen.title":"\u001b\n","other":"x\ny"}}
            """#

        let terminal = try JSONDecoder().decode(ServerTerminal.self, from: Data(json.utf8))

        #expect(terminal.name == "a b")
        #expect(terminal.title == "c d")
        #expect(terminal.labels == ["zen.name": "re view", "other": "x\ny"])
    }

    @Test func distinguishesEmptyMachinesFromOmittedOrNullMachines() throws {
        let empty = try ServerSnapshot.decode(from: Data(#"{"seq":1,"terminals":[],"machines":[]}"#.utf8))
        let omitted = try ServerSnapshot.decode(from: Data(#"{"seq":1,"terminals":[]}"#.utf8))
        let nullMachines = try ServerSnapshot.decode(from: Data(#"{"seq":1,"terminals":[],"machines":null}"#.utf8))

        #expect(empty.machines == [])
        #expect(omitted.machines == nil)
        #expect(nullMachines.machines == nil)
    }

    @Test func rejectsSnapshotMissingTerminals() {
        #expect(throws: ServerError.self) {
            _ = try ServerSnapshot.decode(from: Data(#"{"seq":1}"#.utf8))
        }
    }
}
