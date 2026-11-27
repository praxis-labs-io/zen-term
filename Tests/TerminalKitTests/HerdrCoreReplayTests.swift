import AppKit
import GhosttyKit
import XCTest

@testable import TerminalKit

final class HerdrCoreReplayTests: HerdrCoreTestCase {
    private static let program = """
        stty -echo
        printf 'READY\\n'
        while read line; do
          case $line in
            *paint)
              printf '\\033[38;2;10;20;30m\\033[1m\\033[4:3mSTYLED\\033[0m plain\\n'
              printf '\\033]8;;https://example.com/zen\\033\\\\LINKTEXT\\033]8;;\\033\\\\\\n'
              printf '\\033]2;zen-title\\033\\\\'
              printf '\\033]7;file://%s/tmp/zen-pwd\\033\\\\' "$(hostname)"
              printf '\\033]133;A\\007$ \\033]133;B\\007cmd\\n\\033]133;C\\007out\\n\\033]133;D;0\\007'
              printf '\\033]133;A\\007$ \\033]133;B\\007'
              printf '\\033[?1000h\\033[?1006h\\033[?2004h\\033[?1004h\\033[?1h\\033[5 q\\033[12;7H' ;;
            *kitty) printf '\\033[>1u' ;;
            lines*) n=${line#lines }; i=1
              while [ $i -le $n ]; do echo "L$i"; i=$((i+1)); done ;;
            exit*) exit ${line#exit } ;;
          esac
        done
        """

    private struct Probe: Equatable {
        var mouseCaptured: Bool
        var paste: String
        var focusOut: String
        var upArrow: String
        var escape: String
    }

    private struct State: Equatable {
        var cursor: TerminalGridPoint?
        var title: String?
        var cwd: String?
        var promptRows: Int
        var link: String?
    }

    private func probe(_ surface: GhosttySurface, _ attachment: HerdrAttachment) throws -> Probe {
        let pointer = try XCTUnwrap(surface.surfacePtr)
        var start = attachment.writes.count
        surface.paste("zz")
        let paste = writes(after: start, of: attachment)
        start = attachment.writes.count
        ghostty_surface_set_focus(pointer, true)
        settle(0.3)
        start = attachment.writes.count
        ghostty_surface_set_focus(pointer, false)
        let focus = writes(after: start, of: attachment, timeout: 1)
        ghostty_surface_set_focus(pointer, true)
        settle(0.3)
        start = attachment.writes.count
        try pressUpArrow()
        let up = writes(after: start, of: attachment)
        start = attachment.writes.count
        try pressEscape()
        let escape = writes(after: start, of: attachment)
        return Probe(
            mouseCaptured: ghostty_surface_mouse_captured(pointer), paste: paste, focusOut: focus, upArrow: up,
            escape: escape)
    }

    private func state(_ surface: GhosttySurface, _ grid: TerminalGrid, _ spy: SurfaceSpy) throws -> State {
        let cursor = grid.cursorPoint.map { TerminalGridPoint(row: $0.row - grid.screenTop, column: $0.column) }
        var link: String?
        if let row = rowIndex(grid, { $0 == "LINKTEXT" }), let metrics = surface.cellMetrics,
            let pointer = surface.surfacePtr
        {
            let y = (CGFloat(row - grid.viewportTop) + 0.5) * metrics.cellHeight
            let x = metrics.gridInset + 2.5 * metrics.cellWidth
            for mods in [GHOSTTY_MODS_NONE, GHOSTTY_MODS_SHIFT, GHOSTTY_MODS_SUPER] where link == nil {
                ghostty_surface_mouse_pos(pointer, x, y, mods)
                waitFor(1) { spy.links.last??.isEmpty == false }
                link = spy.links.last ?? nil
                ghostty_surface_mouse_pos(pointer, -1, -1, GHOSTTY_MODS_NONE)
                settle(0.2)
            }
        }
        return State(
            cursor: cursor, title: spy.titles.last, cwd: spy.cwds.last?.path,
            promptRows: (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count, link: link)
    }

    func test_screenStateAndModesSurviveAReattachFromAFreshSurface() throws {
        let terminal = try run(["/bin/sh", "-c", Self.program])
        let spy = SurfaceSpy()
        let (first, firstAttachment, firstGrid) = try attachedSurface(to: terminal, delegate: spy)
        XCTAssertNotNil(awaitLine(firstGrid) { $0 == "READY" })
        let baseline = try probe(first, firstAttachment)

        try type("paint\r")
        XCTAssertNotNil(awaitLine(firstGrid) { $0 == "LINKTEXT" })
        settle(0.5)
        let liveState = try state(first, firstGrid, spy)
        let live = try probe(first, firstAttachment)
        print("SPIKE replay baseline \(baseline)\nSPIKE replay live \(live) \(liveState)")
        XCTAssertNotEqual(live.mouseCaptured, baseline.mouseCaptured, "mouse reporting must change the probe")
        XCTAssertNotEqual(live.paste, baseline.paste, "bracketed paste must change the probe")
        XCTAssertNotEqual(live.focusOut, baseline.focusOut, "focus reporting must change the probe")
        XCTAssertNotEqual(live.upArrow, baseline.upArrow, "application cursor keys must change the probe")
        XCTAssertEqual(liveState.cursor, TerminalGridPoint(row: 11, column: 6))
        XCTAssertEqual(liveState.title, "zen-title")
        XCTAssertEqual(liveState.cwd, "/tmp/zen-pwd")
        XCTAssertEqual(liveState.promptRows, 2)
        detachAll()

        let replaySpy = SurfaceSpy()
        let (surface, attachment, grid) = try attachedSurface(to: terminal, delegate: replaySpy)
        XCTAssertNotNil(awaitLine(grid) { $0 == "LINKTEXT" })
        settle(0.5)
        let replayState = try state(surface, grid, replaySpy)
        let replayed = try probe(surface, attachment)
        let stream = String(decoding: attachment.received, as: UTF8.self)
        print("SPIKE replay after reattach \(replayed) \(replayState)")
        print("SPIKE replay stream \(stream.debugDescription)")
        XCTAssertEqual(replayed.mouseCaptured, live.mouseCaptured, "mouse reporting")
        XCTAssertEqual(replayed.paste, live.paste, "bracketed paste")
        XCTAssertEqual(replayed.focusOut, live.focusOut, "focus reporting")
        XCTAssertEqual(replayed.upArrow, live.upArrow, "application cursor keys")
        XCTAssertEqual(replayState.cursor, liveState.cursor, "cursor position")
        XCTAssertEqual(replayState.title, liveState.title, "title")
        XCTAssertEqual(replayState.cwd, liveState.cwd, "pwd")
        XCTAssertEqual(replayState.link, liveState.link, "OSC 8 hyperlink")
        XCTAssertEqual(replayState.promptRows, liveState.promptRows, "OSC 133 prompt rows")
        XCTAssertTrue(stream.contains("38;2;10;20;30"), "truecolor reaches the surface (stream only)")
        XCTAssertTrue(stream.contains("4:3"), "curly underline reaches the surface (stream only)")
        XCTAssertTrue(stream.contains("\u{1b}[5 q"), "cursor shape reaches the surface (stream only)")

        try type("kitty\r")
        settle(0.5)
        let kitty = try probe(surface, attachment)
        XCTAssertNotEqual(kitty.escape, baseline.escape, "kitty keyboard flags must change the probe")
        detachAll()
        let (kittySurface, kittyAttachment, kittyGrid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(kittyGrid) { $0 == "LINKTEXT" })
        settle(0.5)
        XCTAssertEqual(try probe(kittySurface, kittyAttachment).escape, kitty.escape, "kitty keyboard flags")
    }

    func test_scrollbackDepthReturnedAfterAReattach() throws {
        let terminal = try run(["/bin/sh", "-c", Self.program])
        let (_, _, firstGrid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(firstGrid) { $0 == "READY" })
        try type("lines 3000\r")
        XCTAssertNotNil(awaitLine(firstGrid, timeout: 30) { $0 == "L3000" })
        let liveRows = screen(firstGrid).filter { $0.hasPrefix("L") }.count
        detachAll()

        var returned: [Int: Int] = [:]
        for history in [200, 1000, 5000] {
            let (_, _, grid) = try attachedSurface(to: terminal, history: history)
            XCTAssertNotNil(awaitLine(grid) { $0 == "L3000" })
            settle(1)
            returned[history] = screen(grid).filter { $0.hasPrefix("L") }.count
            detachAll()
        }
        print("SPIKE scrollback: wrote 3000, live surface held \(liveRows), reattach returned \(returned)")
        let rows = try XCTUnwrap(returned[200]).advanced(by: -200)
        XCTAssertEqual(returned[1000], 1000 + rows, "a history of 1000 returns 1000 lines above the screen")
        XCTAssertEqual(
            returned[5000], liveRows, "a history past what was kept returns everything the live surface held")
    }

    func test_whatTheExecBackendReportedAndWhatTheCoreReportsInstead() throws {
        let program = """
            printf 'READY\\n'
            while read line; do
              case $line in
                *secret) stty -echo ;;
                *open) stty echo ;;
                exit*) exit ${line#exit } ;;
              esac
            done
            """
        let terminal = try run(["/bin/sh", "-c", program])
        let spy = SurfaceSpy()
        let (surface, attachment, grid) = try attachedSurface(to: terminal, delegate: spy)
        XCTAssertNotNil(awaitLine(grid) { $0 == "READY" })

        func foreground(until done: @escaping ([String: Any]) -> Bool) -> [String: Any] {
            var found: [String: Any] = [:]
            waitFor(5) {
                let facts = (try? self.rpc("terminal.get", ["terminal": terminal])) ?? [:]
                found = facts["foreground"] as? [String: Any] ?? [:]
                return done(found)
            }
            return found
        }
        let shown = foreground { !$0.isEmpty }
        let group = String(describing: surface.foregroundProcessGroupID)
        print("SPIKE exec: core foreground \(shown), surface group \(group)")
        XCTAssertTrue(
            ["sh", "bash"].contains(shown["name"] as? String), "the core names the foreground program (sh is bash)")
        XCTAssertEqual(shown["password_input"] as? Bool, false, "echo on is not a password prompt")

        try type("secret\r")
        XCTAssertEqual(
            foreground { $0["password_input"] as? Bool == true }["password_input"] as? Bool, true,
            "echo off in canonical mode reads as a password prompt")
        try type("open\r")
        XCTAssertEqual(
            foreground { $0["password_input"] as? Bool == false }["password_input"] as? Bool, false,
            "echo back on clears it")

        try type("exit 7\r")
        XCTAssertTrue(waitFor { attachment.closeReason != nil }, "the core closes the channel when the program ends")
        var exited: [String: Any] = [:]
        waitFor(5) {
            exited = (try? self.rpc("terminal.get", ["terminal": terminal])) ?? [:]
            return exited["state"] as? String == "finished"
        }
        let reason = attachment.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? "nil"
        let code = exited["exit_code"] ?? "nil"
        print("SPIKE exec: close reason \(reason.debugDescription), core exit_code \(code), surface exits \(spy.exits)")
        XCTAssertEqual(exited["exit_code"] as? Int, 7, "the core records the exit code")
        XCTAssertTrue(reason.contains("\"exit_code\":7"), "the CLOSE frame carries the exit code")
        XCTAssertEqual(spy.exits, [], "recorded: the surface learns nothing of the exit on its own")
    }
}
