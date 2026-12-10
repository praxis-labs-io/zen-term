import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@Suite(.leakChecked)
struct TerminalWatchAwakeTests {
    private final class Holds: Sendable {
        private let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
        func append(_ address: String, _ held: Bool) { seen.withLock { $0.append("\(address)=\(held)") } }
        var all: [String] { seen.withLock { $0 } }
    }

    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    private func event(_ seq: Int, _ type: String, _ terminal: String, _ data: String) -> Data {
        let params = #""seq":\#(seq),"type":"\#(type)","terminal":"\#(terminal)","data":\#(data)"#
        return line(#"{"method":"event","params":{\#(params)}}"#)
    }

    private func drain(_ watch: TerminalWatch) async {
        await withCheckedContinuation { done in watch.receive(Data(), at: 0) { done.resume() } }
    }

    @Test func aSnapshotDeliversEachLiveHold_andAnotherMachinesByItsAddress() async {
        let holds = Holds()
        let watch = TerminalWatch(.init(onAwake: holds.append))
        watch.subscribed(
            Data(
                #"""
                {"seq":3,"terminals":[
                {"address":"t1","state":"live","awake":{}},
                {"address":"t2","state":"live"},
                {"address":"air/t5","state":"live","awake":{"until_ms":9}},
                {"address":"t4","state":"finished","awake":{}}]}
                """#.utf8), at: 0)
        await drain(watch)

        #expect(holds.all == ["t1=true", "air/t5=true"])
    }

    @Test func awakeEventsStartAndEndAHold_andItsTerminalEndingOrLeavingTheSnapshotEndsIt() async {
        let holds = Holds()
        let watch = TerminalWatch(.init(onAwake: holds.append))
        watch.subscribed(Data(#"{"seq":0,"terminals":[]}"#.utf8), at: 0)
        watch.receive(event(1, "awake", "t1", #"{"awake":{}}"#) + event(2, "awake", "t1", #"{"awake":null}"#), at: 0) {}
        watch.receive(event(3, "awake", "t2", #"{"awake":{}}"#) + event(4, "finished", "t2", "{}"), at: 0) {}
        watch.receive(
            event(5, "awake", "t3", #"{"awake":{}}"#) + event(6, "lost", "t3", #"{"reason":"holder_lost"}"#), at: 0
        ) {}
        watch.receive(line(#"{"method":"missed","params":{"seq":9,"terminals":[]}}"#), at: 0) {}
        await drain(watch)

        #expect(
            holds.all == ["t1=true", "t1=false", "t2=true", "t2=false", "t3=true", "t3=false"],
            "a lost kept terminal keeps its hold until the snapshot drops it")
    }
}
