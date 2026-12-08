import AppKit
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
        func surfaceTerminated() {}
    }

    private final class Folders: TerminalSurfaceDelegate {
        var seen: [URL] = []
        func surface(_ s: TerminalSurface, cwdDidChange url: URL) { seen.append(url) }
    }

    private static let remoteEvent = #"""
        {"method":"event","params":{"seq":2,"type":"foreground","terminal":"b/t1","data":{"pid":999999,"name":"nvim",\#
        "argv":["nvim","notes.md"],"cwd":"/home/drew/src","shell":false,"password_input":false}}}
        """#

    private func foreground(from event: String) throws -> TerminalForeground {
        let received = OSAllocatedUnfairLock(initialState: [TerminalForeground]())
        let watch = TerminalWatch(
            .init(onForeground: { _, foreground in received.withLock { $0 += foreground.map { [$0] } ?? [] } }))
        watch.subscribed(Data(#"{"seq":1,"terminals":[]}"#.utf8))
        let done = expectation(description: "delivered")
        watch.receive(Data((event + "\n").utf8)) { done.fulfill() }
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

    @MainActor
    func test_aServedSurfaceReadsItsProgramAndFolderFromTheEvent_andAsksItsHostToInterrupt() throws {
        let remote = ForegroundProgram(try foreground(from: Self.remoteEvent))
        XCTAssertNotEqual(kill(remote.pid, 0), 0, "precondition: no process on this Mac holds the pid")
        _ = NSApplication.shared
        let host = Host()
        let folders = Folders()
        let surface = GhosttySurface()
        surface.delegate = folders
        _ = surface.startExternal(TerminalSurfaceConfig(), host: host)
        defer { surface.terminate() }
        XCTAssertTrue(surface.isStarted, "precondition: the surface started")

        surface.reportForeground(remote)
        surface.reportForeground(remote)

        XCTAssertEqual(surface.foreground, remote)
        XCTAssertEqual(surface.currentDirectory, remote.cwd)
        XCTAssertEqual(folders.seen, [try XCTUnwrap(remote.cwd)], "one folder change, not one per event")

        surface.reportForeground(nil)
        XCTAssertNil(surface.foreground)
        XCTAssertEqual(surface.currentDirectory, remote.cwd, "a gap between reads keeps the last folder")
        surface.reportForeground(remote)
        XCTAssertEqual(folders.seen.count, 1, "the same folder after a gap is no change")

        var sent: Bool?
        surface.interrupt { sent = $0 }
        XCTAssertEqual(sent, true)
        XCTAssertEqual(host.interrupts, 1)
    }
}
