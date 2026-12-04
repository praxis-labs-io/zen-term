import AppKit
import XCTest

@testable import TerminalKit

final class GhosttyChildExitCodeTests: XCTestCase {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var codes: [Int32?] = []

        func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { codes.append(code) }
    }

    private func exitCode(of script: String) throws -> [Int32?] {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.orderFront(nil)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let recorder = Recorder()
        let surface = GhosttySurface()
        surface.delegate = recorder
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")

        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, recorder.codes.isEmpty {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return recorder.codes
    }

    func test_aProgramASignalEnds_neverReportsExitZero() throws {
        XCTAssertEqual(try exitCode(of: "kill -9 $$"), [nil])
    }
}
