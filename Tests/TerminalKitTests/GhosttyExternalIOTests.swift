import AppKit
import XCTest
import ZenTermTestSupport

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

    private func mounted(_ script: String, theme: TerminalTheme? = nil, scrollbackLimitBytes: Int? = nil) throws
        -> (GhosttySurface, PTYByteSource, TerminalGrid)
    {
        let source = try PTYByteSource(script: script)
        sources.append(source)
        let surface = GhosttySurface()
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        source.feed = surface.startExternal(
            TerminalSurfaceConfig(theme: theme), host: source, scrollbackLimitBytes: scrollbackLimitBytes)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        source.startReading()
        surface.focus()
        surface.setFocused(true)
        return (surface, source, try XCTUnwrap(surface.grid))
    }

    private func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private func awaitLine(
        _ grid: TerminalGrid, file: StaticString = #filePath, line: UInt = #line, _ match: (String) -> Bool
    ) -> String? {
        waitUntil(screen(grid).contains(where: match), "a matching line on screen", timeout: 20, file: file, line: line)
        return screen(grid).last(where: match)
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
        let (surface, source, grid) = try mounted("printf 'READY\\n'; read line; echo \"GOT:$line\"; exec sleep 100")
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" }, "pushed output never rendered")
        XCTAssertTrue(window.firstResponder === surface.view)

        try type("hello\r", into: surface)

        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:hello" }, "\(screen(grid).filter { !$0.isEmpty })")
        XCTAssertTrue(String(decoding: source.writes, as: UTF8.self).contains("hello"))
        XCTAssertTrue(source.answers.isEmpty, "typed keys went out as replies: \(source.answers)")
    }

    func test_theWriteCallbackAloneSaysASurfaceTookInput() throws {
        let (surface, source, grid) = try mounted("printf 'READY\\n'; exec sleep 100")
        let io = try XCTUnwrap(source.feed)
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" })
        XCTAssertFalse(surface.hasTakenInput, "starting, focus or output counted as input: \(source.writes)")

        surface.paste("x")
        surface.tookInput = false

        waitUntil(io.hasWritten, "a paste to reach the write callback's mark", timeout: 20)
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aScrollbackLimitBoundsThatSurfaceAlone() throws {
        let script = "seq 1 50000; echo END; exec sleep 100"
        let (_, _, limited) = try mounted(script, scrollbackLimitBytes: 1 << 20)
        let (_, _, unlimited) = try mounted(script)
        XCTAssertNotNil(awaitLine(limited) { $0 == "END" })
        XCTAssertNotNil(awaitLine(unlimited) { $0 == "END" })

        XCTAssertLessThan(limited.rowCount, 25_000, "the limit kept the whole output")
        XCTAssertGreaterThan(unlimited.rowCount, 50_000, "a surface with no limit of its own lost output")
    }

    func test_terminateReturnsWhileAFeedIsParkedOnTheAppMailbox_andTellsTheHostOnce() throws {
        let host = QuietHost()
        let surface = GhosttySurface()
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        let io = surface.startExternal(TerminalSurfaceConfig(), host: host)
        let grid = try XCTUnwrap(surface.grid, "ghostty_surface_new failed")
        let fed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            io.feed(Self.markThenTitles(400))
            fed.signal()
        }
        XCTAssertTrue(
            Self.spinWithoutDraining(within: 5) { self.screen(grid).contains("MARK") }, "the feed never reached ghostty"
        )

        let returned = Self.abortUnlessSignaled(within: 5, "terminate deadlocked against a feed parked on the mailbox")
        surface.terminate()
        returned.signal()
        surface.terminate()
        XCTAssertTrue(io.hasFreeAfterFeed, "terminate freed the surface under the feed in flight")

        waitUntil(fed.wait(timeout: .now()) == .success, "the parked feed to finish", timeout: 5)
        waitUntil(!io.hasFreeAfterFeed, "the free put off behind the feed to run", timeout: 5)
        io.feed(Data("after\r\n".utf8))
        XCTAssertEqual(host.terminations, 1)
    }

    // More titles than the app mailbox holds, so with main not draining it the feed parks after MARK.
    private static func markThenTitles(_ count: Int) -> Data {
        var bytes = Data("MARK\r\n".utf8)
        for index in 0..<count { bytes.append(contentsOf: Array("\u{1b}]0;title-\(index)\u{07}".utf8)) }
        return bytes
    }

    // Never runs the run loop, which would tick the app and drain the mailbox the feed is meant to park on.
    private static func spinWithoutDraining(within seconds: Double, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline { if condition() { return true } }
        return false
    }

    // A deadlocked main thread can't fail the test, so a watchdog ends the run rather than letting CI hang.
    private static func abortUnlessSignaled(within seconds: Double, _ message: String) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            guard done.wait(timeout: .now() + seconds) == .timedOut else { return }
            FileHandle.standardError.write(Data("error: \(message)\n".utf8))
            exit(3)
        }
        return done
    }

    func test_aResizeReachesTheSource() throws {
        let (surface, source, grid) = try mounted(
            "printf 'READY\\n'; while read line; do echo \"SIZE:$(stty size)\"; done")
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" })
        _ = try settledColumns(surface, grid)
        let before = try XCTUnwrap(surface.cellMetrics)

        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        waitUntil(
            surface.cellMetrics.map { $0.columns != before.columns } == true, "the surface to resize", timeout: 20)
        let after = try XCTUnwrap(surface.cellMetrics)
        waitUntil(
            source.resizes.last.map { $0 == (after.columns, after.rows) } == true, "the new size at the source",
            timeout: 20)
        try type("x\r", into: surface)

        XCTAssertNotNil(
            awaitLine(grid) { $0 == "SIZE:\(after.rows) \(after.columns)" },
            "\(source.resizes) \(screen(grid).filter { !$0.isEmpty })")
    }

    func test_terminalQueriesAreAnsweredOnceThroughTheAutomaticCallback() throws {
        let (_, source, grid) = try mounted(
            "stty raw -echo min 0 time 20; printf 'Q\\033[c\\033]11;?\\033\\\\'; "
                + "H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane; "
                + "printf '\\nGOT DA1:%s OSC11:%s\\n' \"$(echo $H | grep -o 1b5b3f | wc -l | tr -d ' ')\" "
                + "\"$(echo $H | grep -o 1b5d31313b | wc -l | tr -d ' ')\"; exec sleep 100")
        let line = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT DA1:") }, "\(screen(grid))")

        let answered = String(decoding: source.answers, as: UTF8.self)
        XCTAssertEqual(
            answered.components(separatedBy: "\u{1b}[?").count - 1, 1, "DA1 replies: \(answered.debugDescription)")
        XCTAssertEqual(answered.components(separatedBy: "\u{1b}]11;rgb:").count - 1, 1, answered.debugDescription)
        XCTAssertTrue(source.writes.isEmpty, "replies went out as typed input: \(source.writes)")
        XCTAssertEqual(line, "GOT DA1:1 OSC11:1", "what the program received")
    }

    func test_aSizeReportIsAReply_andTheResizeCarriesTheCellSizeInPixels() throws {
        let (surface, source, grid) = try mounted(
            "stty raw -echo min 0 time 20; printf 'Q\\033[16t'; "
                + "H=$(head -c 40 | od -An -tx1 | tr -d ' \\n'); stty sane; printf '\\nGOT %s\\n' \"$H\"; "
                + "exec sleep 100")
        let line = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT ") }, "\(screen(grid))")
        let metrics = try XCTUnwrap(surface.cellMetrics)
        let scale = try XCTUnwrap(surface.view.window?.backingScaleFactor)
        let cell = try XCTUnwrap(source.cellSizes.last)

        XCTAssertEqual(cell.width, Int((metrics.cellWidth * scale).rounded()))
        XCTAssertEqual(cell.height, Int((metrics.cellHeight * scale).rounded()))
        let report = "\u{1b}[6;\(cell.height);\(cell.width)t"
        XCTAssertEqual(String(decoding: source.answers, as: UTF8.self), report)
        XCTAssertTrue(source.writes.isEmpty, "the size report went out as typed input: \(source.writes)")
        XCTAssertNotEqual(line, "GOT ", "the program got no size report")
    }

    func test_focusGoesToTheFocusCallback_andNeverAsAnInBandReport() throws {
        let (surface, source, grid) = try mounted("printf '\\033[?1004hREADY\\n'; exec sleep 100")
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" })
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        waitUntil(source.focuses.last == true, "focus in at the source", timeout: 20)

        surface.setFocused(false)
        waitUntil(source.focuses.last == false, "focus out at the source", timeout: 20)
        surface.setFocused(true)
        waitUntil(source.focuses.last == true, "focus in at the source", timeout: 20)

        let sent = String(decoding: source.writes + source.answers, as: UTF8.self)
        XCTAssertFalse(sent.contains("\u{1b}[I") || sent.contains("\u{1b}[O"), sent.debugDescription)
    }

    func test_theHostHearsTheStartingThemeAndEachNewOne() throws {
        let first = Self.theme(background: TerminalColor(red: 0x10, green: 0x20, blue: 0x30))
        let (surface, source, _) = try mounted("exec sleep 100", theme: first)
        XCTAssertEqual(source.themesSeen, [first])

        let second = Self.theme(background: TerminalColor(red: 0xf0, green: 0xf0, blue: 0xe0))
        surface.applyAppearance(theme: second, behavior: .default)

        XCTAssertEqual(source.themesSeen, [first, second])
    }

    private static func theme(background: TerminalColor) -> TerminalTheme {
        let gray = TerminalColor(red: 0x80, green: 0x80, blue: 0x80)
        return TerminalTheme(
            fontName: "Menlo", fontSize: 13, background: background,
            foreground: TerminalColor(red: 0xee, green: 0xee, blue: 0xee),
            cursor: TerminalColor(red: 0xff, green: 0x00, blue: 0x80), selectionBackground: gray,
            ansi: Array(repeating: gray, count: 16))
    }
    private final class QuietHost: ExternalTerminalIO {
        private(set) var terminations = 0
        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated() { terminations += 1 }
    }
}
