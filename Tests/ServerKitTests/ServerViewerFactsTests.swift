import AppKit
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// What a pane tells its server terminal besides keystrokes: theme and cell size, focus, and replies, and what a
// reattached pane is shown.
final class ServerViewerFactsTests: ServedSurfaceTestCase {
    @MainActor
    func test_aDetachedTerminalAnswersOSC11OSC4AndDSR996FromTheLastThemeSent() async throws {
        let dark = Self.theme(background: TerminalColor(red: 0x10, green: 0x20, blue: 0x30))
        var light = Self.theme(background: TerminalColor(red: 0xf0, green: 0xf0, blue: 0xe0))
        light.ansi[1] = TerminalColor(red: 0xa1, green: 0xb2, blue: 0xc3)
        let (surface, grid) = try await served(
            "printf 'READY\\n'; while [ ! -e go ]; do sleep 0.1; done; stty raw -echo min 1 time 0; "
                + "printf '\\033]11;?\\033\\\\\\033]4;1;?\\033\\\\\\033[?996n'; IFS= read -r -d n ANSWERS; "
                + "printf '%sn' \"$ANSWERS\" > out.tmp; mv out.tmp out; exec sleep 100",
            theme: dark)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")

        surface.applyAppearance(theme: light, behavior: .default)
        server?.detachAll()
        server = nil
        surface.terminate()
        FileManager.default.createFile(atPath: root.scratch.appendingPathComponent("go").path, contents: nil)

        let out = root.scratch.appendingPathComponent("out")
        await waitUntil("the program to finish reading its answers", timeout: Self.serverTimeout) {
            FileManager.default.fileExists(atPath: out.path)
        }
        let answers = String(decoding: (try? Data(contentsOf: out)) ?? Data(), as: UTF8.self)
        XCTAssertTrue(answers.contains("\u{1b}]11;rgb:f0f0/f0f0/e0e0"), answers.debugDescription)
        XCTAssertTrue(answers.contains("\u{1b}]4;1;rgb:a1a1/b2b2/c3c3"), answers.debugDescription)
        XCTAssertTrue(
            answers.contains("\u{1b}[?997;2n"), "a light background answers light: \(answers.debugDescription)")
    }

    @MainActor
    func test_aFocusChangeReachesAProgramWithFocusReportingOn_once() async throws {
        let (surface, grid) = try await served(
            "stty raw -echo min 1 time 0; printf '\\033[?1004hREADY\\r\\n'; IFS= read -r -d I BEFORE; "
                + "printf 'IN\\r\\n'; IFS= read -r -d Z REST; stty sane; "
                + "printf 'GOT %s\\n' \"$(printf %s \"$REST\" | od -An -tx1 | tr -d ' \\n')\"; exec sleep 100")
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        surface.focus()
        surface.setFocused(true)
        let focusIn = await awaitLine(grid) { $0 == "IN" }
        XCTAssertNotNil(focusIn, "focus in never reached the program: \(screen(grid))")
        surface.setFocused(false)
        server?.linkForTesting(of: surface)?.surfaceWrote(Data("Z".utf8))

        let got = await awaitLine(grid) { $0.hasPrefix("GOT") }
        XCTAssertEqual(got, "GOT 1b5b4f", "focus out alone follows the one focus in: \(screen(grid))")
    }

    func test_aReplyArrivesAsAutomaticInput_soItNeverMakesItsViewerTheOneWhoseSizeCounts() async throws {
        let reply = Data("\u{1b}[?62;22c".utf8)
        let script =
            "stty raw -echo; head -c 1 > /dev/null; printf 'TYPED\\r\\n'; "
            + "head -c \(reply.count) > /dev/null; printf 'REPLIED\\r\\n'; exec cat > /dev/null"
        let terminal = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sh", "-c", script], cwd: root.scratch.path, labels: [:]))
        let log = StreamLog()
        let typing = try await connection.attach(terminal.address, columns: 80, rows: 24) { log.record($0) }
        let answering = try await connection.attach(terminal.address, columns: 100, rows: 30) { _ in }
        attachments = [typing, answering]
        typing.write(Data("x".utf8))
        await waitUntil("the program to read the typed key", timeout: Self.serverTimeout) { log.text.contains("TYPED") }
        await waitUntil("the typing viewer's size to apply", timeout: Self.serverTimeout) {
            await self.columns(of: terminal) == 80
        }

        answering.answer(reply)
        await waitUntil("the program to read the reply", timeout: Self.serverTimeout) { log.text.contains("REPLIED") }
        let afterReply = await columns(of: terminal)
        XCTAssertEqual(afterReply, 80, "a reply made its viewer active, as typed input does")

        answering.write(Data("y".utf8))
        await waitUntil("typed input to make its viewer active", timeout: Self.serverTimeout) {
            await self.columns(of: terminal) == 100
        }
    }

    @MainActor
    func test_aReattachedPaneShowsTheAgentsLastState() async throws {
        let first = StatusSpy()
        let (surface, _) = try await served(
            "printf '\\033]7501;state=blocked:app=claude-code:kind=permission\\007READY\\n'; exec sleep 100",
            delegate: first)
        let blocked = TerminalProgramStatus.State.blocked(.permission)
        await waitUntil("the first pane to see the blocked state", timeout: Self.serverTimeout) {
            first.statuses.last??.state == blocked
        }
        let terminals = try await connection.terminals(labels: ["owner": tag])
        let terminal = try XCTUnwrap(terminals.first)
        server?.detachAll()
        server = nil
        surface.terminate()

        let second = StatusSpy()
        _ = try await reattached(to: terminal, delegate: second)

        await waitUntil("the reattached pane to see the blocked state", timeout: Self.serverTimeout) {
            second.statuses.last??.state == blocked
        }
        XCTAssertEqual(second.statuses.last??.app, "claude-code")
    }

    private func columns(of terminal: ServerTerminal) async -> Int? {
        try? await connection.terminal(terminal.address).columns
    }

    @MainActor
    private func reattached(to terminal: ServerTerminal, delegate: TerminalSurfaceDelegate) async throws
        -> TerminalGrid
    {
        let surface = mountedSurface(delegate: delegate)
        let link = SurfaceLink()
        let feed = surface.startExternal(TerminalSurfaceConfig(), host: link)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let attachment = try await connection.attach(terminal.address, columns: 80, rows: 24, history: 200) {
            event in
            if case .output(let bytes) = event { feed.feed(bytes) }
        }
        link.attachment = attachment
        attachments.append(attachment)
        return try XCTUnwrap(surface.grid)
    }

    private static func theme(background: TerminalColor) -> TerminalTheme {
        let gray = TerminalColor(red: 0x80, green: 0x80, blue: 0x80)
        return TerminalTheme(
            fontName: "Menlo", fontSize: 13, background: background,
            foreground: TerminalColor(red: 0xee, green: 0xee, blue: 0xee),
            cursor: TerminalColor(red: 0xff, green: 0x00, blue: 0x80), selectionBackground: gray,
            ansi: Array(repeating: gray, count: 16))
    }
}

private final class StatusSpy: TerminalSurfaceDelegate {
    var statuses: [TerminalProgramStatus?] = []

    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        statuses.append(status)
    }
}
