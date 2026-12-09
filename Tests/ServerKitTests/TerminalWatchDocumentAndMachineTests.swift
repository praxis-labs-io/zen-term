import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@Suite(.leakChecked)
struct TerminalWatchDocumentAndMachineTests {
    private final class Heard: Sendable {
        private let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
        func append(_ word: String) { seen.withLock { $0.append(word) } }
        var all: [String] { seen.withLock { $0 } }

        var handlers: ServerConnection.TerminalWatchHandlers {
            .init(
                onDocument: { self.append("doc \($0.machine ?? "here")/\($0.name)@\($0.version)") },
                onMissed: { self.append("missed") },
                onMachines: { machines, _ in
                    self.append("machines " + machines.map { "\($0.name)=\($0.state)" }.joined(separator: ","))
                })
        }
    }

    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    private func drain(_ watch: TerminalWatch) async {
        await withCheckedContinuation { done in watch.receive(Data(), at: 0) { done.resume() } }
    }

    private func doc(_ seq: Int, version: Int, machine: String = "") -> Data {
        let data = #"{"name":"zenterm","version":\#(version)}"#
        return line(#"{"method":"event","params":{"seq":\#(seq),"type":"doc"\#(machine),"data":\#(data)}}"#)
    }

    private func machine(_ id: String, _ name: String, _ state: String) -> String {
        #"{"id":"\#(id)","name":"\#(name)","target":"\#(name)","host":"\#(name)","state":"\#(state)"}"#
    }

    @Test func aDocEventHereOrFromAMachineDeliversItsNameMachineAndVersion_andAStaleOneIsDropped() async {
        let heard = Heard()
        let watch = TerminalWatch(heard.handlers)
        watch.subscribed(Data(#"{"seq":4,"terminals":[]}"#.utf8), at: 0)
        watch.receive(doc(4, version: 1), at: 0) {}
        watch.receive(doc(5, version: 2), at: 0) {}
        watch.receive(doc(6, version: 9, machine: #","machine":"air""#), at: 0) {}
        await drain(watch)

        #expect(heard.all == ["missed", "doc here/zenterm@2", "doc air/zenterm@9"])
    }

    @Test func everySubscribeAndEveryMissedAskForAReread() async {
        let heard = Heard()
        let watch = TerminalWatch(heard.handlers)
        watch.subscribed(Data(#"{"seq":0,"terminals":[]}"#.utf8), at: 0)
        await drain(watch)
        #expect(heard.all == ["missed"])

        watch.receive(line(#"{"method":"missed","params":{"seq":3,"terminals":[]}}"#), at: 0) {}
        watch.subscribed(Data(#"{"seq":7,"terminals":[]}"#.utf8), at: 0)
        await drain(watch)

        #expect(heard.all == ["missed", "missed", "missed"])
    }

    @Test func machinesComeFromTheSnapshot_thenEachMachineEventByIdThroughARenameAndARemoval() async {
        let heard = Heard()
        let watch = TerminalWatch(heard.handlers)
        watch.subscribed(
            Data(#"{"seq":1,"terminals":[],"machines":[\#(machine("c1", "air", "connecting"))]}"#.utf8), at: 0)
        for (seq, data) in [
            (2, machine("c1", "air", "connected")), (3, machine("c2", "box", "needs_login")),
            (4, machine("c1", "laptop", "unreachable")), (5, machine("c2", "box", "removed")),
            (6, machine("c9", "gone", "removed")),
        ] {
            watch.receive(line(#"{"method":"event","params":{"seq":\#(seq),"type":"machine","data":\#(data)}}"#), at: 0)
            {}
        }
        await drain(watch)

        #expect(
            heard.all == [
                "machines air=connecting", "missed", "machines air=connected", "machines air=connected,box=needs_login",
                "machines laptop=unreachable,box=needs_login", "machines laptop=unreachable",
            ])
    }

    @Test func aSnapshotThatListsNoMachinesDeliversNone_andAPolledListDeliversEveryMachine() async {
        let heard = Heard()
        let watch = TerminalWatch(heard.handlers)
        watch.subscribed(Data(#"{"seq":0,"terminals":[]}"#.utf8), at: 0)
        watch.polled(Data(#"{"machines":[\#(machine("c1", "air", "connected"))]}"#.utf8), at: 0)
        await drain(watch)

        #expect(heard.all == ["missed", "machines air=connected"])
    }
}
