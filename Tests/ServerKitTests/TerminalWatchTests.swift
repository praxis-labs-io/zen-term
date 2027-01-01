import XCTest

@testable import ServerKit

final class TerminalWatchTests: XCTestCase {
    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func append(_ change: String) { lock.withLock { seen.append(change) } }
        var all: [String] { lock.withLock { seen } }
    }

    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    private func drain(_ watch: TerminalWatch) {
        let done = expectation(description: "delivered")
        watch.receive(Data(), at: 0) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func test_aSnapshotClearsATerminalItNoLongerLists_andEventsAtOrBelowItsSeqAreDropped() {
        let changes = Changes()
        let watch = TerminalWatch(
            .init(onForeground: { address, foreground in
                changes.append("\(address)=\(foreground.map { "\($0.pid)\($0.passwordInput ? "p" : "")" } ?? "nil")")
            }))
        watch.subscribed(
            Data(#"{"seq":5,"terminals":[{"address":"t1","foreground":{"pid":11,"password_input":true}}]}"#.utf8), at: 0
        )
        watch.receive(
            line(#"{"method":"event","params":{"seq":5,"type":"foreground","terminal":"t2","data":{"pid":22}}}"#)
                + Data(#"{"method":"event","params":{"seq":6,"type":"foreground","terminal":"t2","#.utf8), at: 0
        ) {}
        watch.receive(line(#""data":{"pid":23}}}"#), at: 0) {}
        watch.receive(
            line(#"{"method":"missed","params":{"seq":9,"terminals":[{"address":"t2","foreground":null}]}}"#), at: 0
        ) {}
        drain(watch)

        XCTAssertEqual(changes.all, ["t1=11p", "t2=23", "t2=nil", "t1=nil"])
    }

    func test_aStartedRestartedOrRelabeledTerminal_andEachSnapshot_reportAnAppearance() {
        let appearances = Changes()
        let watch = TerminalWatch(.init(onAppearance: { appearances.append("appeared") }))
        func event(_ seq: Int, _ type: String) -> Data {
            line(#"{"method":"event","params":{"seq":\#(seq),"type":"\#(type)","terminal":"t1","data":{}}}"#)
        }

        watch.subscribed(Data(#"{"seq":1,"terminals":[]}"#.utf8), at: 0)
        drain(watch)
        XCTAssertEqual(appearances.all.count, 1, "a connection's first snapshot")
        watch.receive(event(2, "created"), at: 0) {}
        watch.receive(event(3, "foreground"), at: 0) {}
        watch.receive(event(4, "labels"), at: 0) {}
        watch.receive(event(5, "finished"), at: 0) {}
        watch.receive(event(6, "removed"), at: 0) {}
        watch.receive(event(7, "restarted"), at: 0) {}
        drain(watch)
        XCTAssertEqual(appearances.all.count, 4, "created, labels and restarted, and no other event")
        watch.receive(line(#"{"method":"missed","params":{"seq":9,"terminals":[]}}"#), at: 0) {}
        drain(watch)
        XCTAssertEqual(appearances.all.count, 5, "a snapshot after missed events")
    }

    func test_aTerminalsLabelsComeWithEachSnapshotAndChange_andAnEventWithoutThemSaysNothing() {
        let changes = Changes()
        let watch = TerminalWatch(
            .init(onLabels: { address, labels in
                changes.append("\(address)=\(labels.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" })")
            }))
        func event(_ seq: Int, _ data: String) -> Data {
            line(#"{"method":"event","params":{"seq":\#(seq),"type":"labels","terminal":"air/t1","data":\#(data)}}"#)
        }

        watch.subscribed(
            Data(#"{"seq":1,"terminals":[{"address":"t1","labels":{"a":"1","b":"2"}},{"address":"t2"}]}"#.utf8), at: 0)
        watch.receive(event(2, #"{"labels":{"a":"3"}}"#), at: 0) {}
        watch.receive(event(3, #"{"labels":{}}"#), at: 0) {}
        watch.receive(event(4, "{}"), at: 0) {}
        watch.receive(
            line(#"{"method":"missed","params":{"seq":9,"terminals":[{"address":"t1","labels":{}}]}}"#), at: 0
        ) {}
        drain(watch)

        XCTAssertEqual(
            changes.all, [#"t1=["a:1", "b:2"]"#, #"air/t1=["a:3"]"#, "air/t1=[]", "t1=[]"])
    }

    func test_aMachineThatReconnects_andARestart_sayTheLabelsHeldThen() {
        let changes = Changes()
        let watch = TerminalWatch(
            .init(onLabels: { address, labels in changes.append("\(address)=\(labels.keys.sorted())") }))
        func event(_ seq: Int, _ type: String, _ labels: String) -> Data {
            let data = #"{"address":"air/t1","state":"live","labels":\#(labels)}"#
            return line(
                #"{"method":"event","params":{"seq":\#(seq),"type":"\#(type)","terminal":"air/t1","data":\#(data)}}"#)
        }

        watch.subscribed(
            Data(#"{"seq":1,"terminals":[{"address":"air/t1","labels":{"mark":"true","name":"lead"}}]}"#.utf8), at: 0)
        watch.receive(event(2, "created", #"{"name":"lead"}"#), at: 0) {}
        watch.receive(event(3, "restarted", "{}"), at: 0) {}
        drain(watch)

        XCTAssertEqual(changes.all, [#"air/t1=["mark", "name"]"#, #"air/t1=["name"]"#, "air/t1=[]"])
    }

    func test_onlyAFinishedEventReportsAnEnding_notALossARemovalOrASnapshotWithoutTheTerminal() {
        let finished = Changes()
        let watch = TerminalWatch(.init(onFinished: { finished.append($0) }))
        func event(_ seq: Int, _ type: String, _ terminal: String) -> Data {
            line(#"{"method":"event","params":{"seq":\#(seq),"type":"\#(type)","terminal":"\#(terminal)","data":{}}}"#)
        }

        watch.subscribed(Data(#"{"seq":1,"terminals":[{"address":"t1"},{"address":"air/t2"}]}"#.utf8), at: 0)
        watch.receive(event(2, "lost", "t1"), at: 0) {}
        watch.receive(event(3, "removed", "air/t2"), at: 0) {}
        watch.receive(line(#"{"method":"missed","params":{"seq":4,"terminals":[]}}"#), at: 0) {}
        drain(watch)
        XCTAssertEqual(finished.all, [])

        watch.receive(event(5, "finished", "air/t3"), at: 0) {}
        drain(watch)
        XCTAssertEqual(finished.all, ["air/t3"])
    }
}
