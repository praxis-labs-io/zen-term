import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@Suite(.leakChecked)
struct TerminalWatchStatusTests {
    private final class Statuses: Sendable {
        private let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
        func append(_ address: String, _ status: ServerProgramStatus?) {
            let word = status.map { "\($0.report?.state ?? "none")/\($0.turn)" } ?? "nil"
            seen.withLock { $0.append("\(address)=\(word)") }
        }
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

    @Test func aSnapshotDeliversEachLiveReportedTerminalsStatusAndTurn_andSkipsOneThatNeverReportedOrFinished() async {
        let statuses = Statuses()
        let watch = TerminalWatch(.init(onStatus: statuses.append))
        watch.subscribed(
            Data(
                #"""
                {"seq":3,"terminals":[
                {"address":"t1","state":"live","turn":2,"status":{"state":"blocked","kind":"permission","app":"claude-code","msg":"Allow?"}},
                {"address":"t2","state":"live","turn":0,"status":null},
                {"address":"t3","state":"live","turn":1,"status":null},
                {"address":"t4","state":"finished","turn":3,"status":null}]}
                """#.utf8), at: 0)
        await drain(watch)

        #expect(statuses.all == ["t1=blocked/2", "t3=none/1"])
    }

    @Test func statusAndTurnEventsUpdateTheRecord_andAStaleEventIsDropped() async {
        let statuses = Statuses()
        let watch = TerminalWatch(.init(onStatus: statuses.append))
        let working = #"{"address":"t1","state":"live","turn":0,"status":{"state":"working"}}"#
        watch.subscribed(Data(#"{"seq":4,"terminals":[\#(working)]}"#.utf8), at: 0)
        watch.receive(event(4, "status", "t1", #"{"status":{"state":"idle"}}"#), at: 0) {}
        watch.receive(event(5, "status", "t1", #"{"status":{"state":"done"}}"#), at: 0) {}
        watch.receive(event(6, "turn", "t1", #"{"turn":1,"state":"done"}"#), at: 0) {}
        watch.receive(event(7, "status", "t1", #"{"status":{"state":"done"}}"#), at: 0) {}
        await drain(watch)

        #expect(statuses.all == ["t1=working/0", "t1=done/0", "t1=done/1"])
    }

    @Test func aFinishedRemovedOrLostTerminal_andOneASnapshotNoLongerLists_clearsItsStatus() async {
        let statuses = Statuses()
        let watch = TerminalWatch(.init(onStatus: statuses.append))
        let blocked = #"{"status":{"state":"blocked"}}"#
        watch.subscribed(Data(#"{"seq":0,"terminals":[]}"#.utf8), at: 0)
        watch.receive(event(1, "status", "t1", blocked) + event(2, "finished", "t1", "{}"), at: 0) {}
        watch.receive(event(3, "status", "t2", blocked) + event(4, "removed", "t2", "{}"), at: 0) {}
        watch.receive(event(5, "status", "t3", blocked) + event(6, "lost", "t3", #"{"reason":"holder_lost"}"#), at: 0) {
        }
        watch.receive(event(7, "status", "t4", blocked), at: 0) {}
        watch.receive(line(#"{"method":"missed","params":{"seq":9,"terminals":[]}}"#), at: 0) {}
        await drain(watch)

        #expect(
            statuses.all == [
                "t1=blocked/0", "t1=nil", "t2=blocked/0", "t2=nil", "t3=blocked/0", "t3=nil", "t4=blocked/0", "t4=nil",
            ])
    }

    @Test func aRestartedTerminalKeepsTheTurnCountTheServerCarriesOver() async {
        let statuses = Statuses()
        let watch = TerminalWatch(.init(onStatus: statuses.append))
        watch.subscribed(Data(#"{"seq":0,"terminals":[]}"#.utf8), at: 0)
        watch.receive(event(1, "created", "t1", #"{"state":"live","turn":0,"status":{"state":"working"}}"#), at: 0) {}
        watch.receive(event(2, "turn", "t1", #"{"turn":5,"state":"idle"}"#), at: 0) {}
        watch.receive(event(3, "lost", "t1", #"{"reason":"holder_lost"}"#), at: 0) {}
        watch.receive(event(4, "restarted", "t1", #"{"state":"live","turn":5,"status":null}"#), at: 0) {}
        watch.receive(event(5, "status", "t1", #"{"status":{"state":"working"}}"#), at: 0) {}
        await drain(watch)

        #expect(statuses.all == ["t1=working/0", "t1=working/5", "t1=nil", "t1=none/5", "t1=working/5"])
    }
}
