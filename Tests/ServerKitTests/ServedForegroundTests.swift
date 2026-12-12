import Foundation
import XCTest
import os

@testable import ServerKit
@testable import TerminalKit

// A served pane's program and folder come from the server's foreground event, for a pid on any machine.
final class ServedForegroundTests: XCTestCase {
    private final class Host: ExternalTerminalIO {
        var interrupts = 0
        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceInterrupted(_ done: @escaping (Bool) -> Void) {
            interrupts += 1
            done(true)
        }
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) {}
    }

    private static let remoteEvent = #"""
        {"method":"event","params":{"seq":2,"type":"foreground","terminal":"b/t1","data":{"pid":999999,"name":"nvim",\#
        "argv":["nvim","notes.md"],"cwd":"/home/drew/src","shell":false,"password_input":false}}}
        """#

    private func foreground(from event: String) throws -> TerminalForeground {
        let received = OSAllocatedUnfairLock(initialState: [TerminalForeground]())
        let watch = TerminalWatch(
            .init(onForeground: { _, foreground in received.withLock { $0 += foreground.map { [$0] } ?? [] } }))
        watch.subscribed(Data(#"{"seq":1,"terminals":[]}"#.utf8), at: 0)
        let done = expectation(description: "delivered")
        watch.receive(Data((event + "\n").utf8), at: 0) { done.fulfill() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(received.withLock { $0.last })
    }

    func test_aForegroundEventCarriesTheProgramItsArgumentsItsFolderAndWhetherTheShellIsInFront() throws {
        let event = try foreground(from: Self.remoteEvent)

        XCTAssertEqual(
            event,
            TerminalForeground(pid: 999_999, name: "nvim", argv: ["nvim", "notes.md"], cwd: "/home/drew/src"))
        XCTAssertEqual(
            ForegroundProgram(event),
            ForegroundProgram(
                pid: 999_999, name: "nvim", argv: ["nvim", "notes.md"],
                cwd: URL(fileURLWithPath: "/home/drew/src", isDirectory: true)))
        XCTAssertTrue(ForegroundProgram(TerminalForeground(pid: 7, name: "zsh", shell: true)).atShell)
        XCTAssertNil(ForegroundProgram(TerminalForeground(pid: 7)).cwd, "an unknown folder is no folder")
    }

    func test_aReadMovesThePaneOnlyToAKnownFolderItIsNotAlreadyIn() throws {
        let remote = ForegroundProgram(try foreground(from: Self.remoteEvent))
        let src = try XCTUnwrap(remote.cwd)
        let elsewhere = URL(fileURLWithPath: "/home/drew", isDirectory: true)

        XCTAssertEqual(remote.folderChange(from: nil), src)
        XCTAssertEqual(remote.folderChange(from: elsewhere), src)
        XCTAssertNil(remote.folderChange(from: src), "the same folder is no change")
        XCTAssertNil(ForegroundProgram(pid: 7).folderChange(from: src), "an unknown folder keeps the last one")
    }

    func test_aServedPaneAsksItsHostToInterrupt_untilItsTerminalEnds() {
        let host = Host()
        let io = GhosttyExternalIO(host: host)
        var sent: [Bool] = []

        io.interrupt { sent.append($0) }
        io.end(by: .agent)
        io.interrupt { sent.append($0) }

        XCTAssertEqual(sent, [true, false])
        XCTAssertEqual(host.interrupts, 1)
    }
}
