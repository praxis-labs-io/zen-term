import XCTest

@testable import ServerKit

final class ForegroundWatchTests: XCTestCase {
    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func append(_ change: String) { lock.withLock { seen.append(change) } }
        var all: [String] { lock.withLock { seen } }
    }

    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    private func drain(_ watch: ForegroundWatch) {
        let done = expectation(description: "delivered")
        watch.receive(Data()) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func test_aSnapshotClearsATerminalItNoLongerLists_andEventsAtOrBelowItsSeqAreDropped() {
        let changes = Changes()
        let watch = ForegroundWatch { address, foreground in
            changes.append("\(address)=\(foreground.map { "\($0.pid)\($0.passwordInput ? "p" : "")" } ?? "nil")")
        }
        watch.subscribed(
            Data(#"{"seq":5,"terminals":[{"address":"t1","foreground":{"pid":11,"password_input":true}}]}"#.utf8))
        watch.receive(
            line(#"{"method":"event","params":{"seq":5,"type":"foreground","terminal":"t2","data":{"pid":22}}}"#)
                + Data(#"{"method":"event","params":{"seq":6,"type":"foreground","terminal":"t2","#.utf8)
        ) {}
        watch.receive(line(#""data":{"pid":23}}}"#)) {}
        watch.receive(line(#"{"method":"missed","params":{"seq":9,"terminals":[{"address":"t2","foreground":null}]}}"#))
        {}
        drain(watch)

        XCTAssertEqual(changes.all, ["t1=11p", "t2=23", "t2=nil", "t1=nil"])
    }
}
