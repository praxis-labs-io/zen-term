import AppKit
import XCTest

@testable import TerminalKit

final class GhosttyExternalIOTests: XCTestCase {
    private var window: NSWindow!
    private var surfaces: [GhosttySurface] = []
    private var sources: [PTYByteSource] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDown() {
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        for source in sources { source.stop() }
        surfaces = []
        sources = []
        window.close()
        window = nil
        super.tearDown()
    }

    private func mounted(_ script: String) throws -> (GhosttySurface, PTYByteSource, TerminalGrid) {
        let source = try PTYByteSource(script: script)
        sources.append(source)
        let surface = GhosttySurface()
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        source.feed = surface.startExternal(TerminalSurfaceConfig(), host: source)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        source.startReading()
        surface.focus()
        surface.setFocused(true)
        return (surface, source, try XCTUnwrap(surface.grid))
    }

    @discardableResult
    private func waitFor(_ timeout: TimeInterval = 20, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    private func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private func awaitLine(_ grid: TerminalGrid, _ match: (String) -> Bool) -> String? {
        var found: String?
        waitFor {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }

    private static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46, "\r": 36,
    ]

    private func type(_ text: String, into surface: GhosttySurface) throws {
        for character in text {
            let code = try XCTUnwrap(Self.keyCodes[character])
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                let event = try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: String(character),
                        charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code))
                window.sendEvent(event)
            }
        }
    }

    func test_typedKeysReachTheSource_andItsOutputRenders() throws {
        let (surface, _, grid) = try mounted("printf 'READY\\n'; read line; echo \"GOT:$line\"; exec sleep 100")
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" }, "pushed output never rendered")
        XCTAssertTrue(window.firstResponder === surface.view)

        try type("hello\r", into: surface)

        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:hello" }, "\(screen(grid).filter { !$0.isEmpty })")
    }

    func test_terminateTellsTheHostOnce() throws {
        let (surface, source, _) = try mounted("exec sleep 100")
        XCTAssertEqual(source.terminations, 0)

        surface.terminate()
        surface.terminate()

        XCTAssertEqual(source.terminations, 1)
    }

    func test_aResizeReachesTheSource() throws {
        let (surface, source, grid) = try mounted(
            "printf 'READY\\n'; while read line; do echo \"SIZE:$(stty size)\"; done")
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" })
        _ = try settledColumns(surface, grid)
        let before = try XCTUnwrap(surface.cellMetrics)

        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertTrue(waitFor { surface.cellMetrics.map { $0.columns != before.columns } == true })
        let after = try XCTUnwrap(surface.cellMetrics)
        XCTAssertTrue(waitFor { source.resizes.last.map { $0 == (after.columns, after.rows) } == true })
        try type("x\r", into: surface)

        XCTAssertNotNil(
            awaitLine(grid) { $0 == "SIZE:\(after.rows) \(after.columns)" },
            "\(source.resizes) \(screen(grid).filter { !$0.isEmpty })")
    }

    func test_terminalQueriesAreAnsweredOnceThroughTheWriteCallback() throws {
        let (_, source, grid) = try mounted(
            "stty raw -echo min 0 time 20; printf 'Q\\033[c\\033]11;?\\033\\\\'; "
                + "H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane; "
                + "printf '\\nGOT DA1:%s OSC11:%s\\n' \"$(echo $H | grep -o 1b5b3f | wc -l | tr -d ' ')\" "
                + "\"$(echo $H | grep -o 1b5d31313b | wc -l | tr -d ' ')\"; exec sleep 100")
        let line = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT DA1:") }, "\(screen(grid))")

        let written = String(decoding: source.writes, as: UTF8.self)
        XCTAssertEqual(
            written.components(separatedBy: "\u{1b}[?").count - 1, 1, "DA1 replies: \(written.debugDescription)")
        XCTAssertEqual(written.components(separatedBy: "\u{1b}]11;rgb:").count - 1, 1, written.debugDescription)
        XCTAssertEqual(line, "GOT DA1:1 OSC11:1", "what the program received")
    }
}
