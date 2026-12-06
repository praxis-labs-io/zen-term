import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// What a server terminal reports to its pane in place of a child process: exit, foreground, password prompt.
final class ServerTerminalReportTests: ServedSurfaceTestCase {
    private static let prompt = """
        printf 'READY\\n'
        while read line; do
          case $line in
            secret) stty -echo ;;
            open) stty echo ;;
            exit*) exit ${line#exit } ;;
            die) kill -9 $$ ;;
          esac
        done
        """

    @MainActor
    func test_theProgramsExitCodeReachesSurfaceDidExit() async throws {
        let spy = ExitSpy()
        let (surface, grid) = try await served(Self.prompt, delegate: spy)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")

        type("exit 7", into: surface)

        let exited = await waitFor { !spy.exits.isEmpty }
        XCTAssertTrue(exited, "the program's exit never reached the surface")
        XCTAssertEqual(spy.exits, [7])
        XCTAssertNil(surface.foregroundProcessGroupID, "an ended terminal still reports a foreground")
    }

    @MainActor
    func test_aProgramASignalEnds_neverReportsExitZero() async throws {
        let spy = ExitSpy()
        let (surface, grid) = try await served(Self.prompt, delegate: spy, restartsWhenLost: false)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")

        type("die", into: surface)

        let exited = await waitFor { !spy.exits.isEmpty }
        XCTAssertTrue(exited, "the program's death never reached the surface")
        XCTAssertEqual(spy.exits, [nil])
    }

    @MainActor
    func test_theForegroundIsTheTerminalsProgram() async throws {
        let (surface, grid) = try await served(Self.prompt)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")
        let terminals = try await connection.terminals(labels: ["owner": tag])
        let terminal = try XCTUnwrap(terminals.first)
        let pid = try XCTUnwrap(terminal.pid)

        let reported = await waitFor { surface.foregroundProcessGroupID == pid_t(pid) }

        XCTAssertTrue(reported, "foreground \(String(describing: surface.foregroundProcessGroupID)), program \(pid)")
    }

    @MainActor
    func test_echoOffTurnsSecureInputOn_andEchoOnTurnsItOff() async throws {
        let (surface, grid) = try await served(Self.prompt)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")
        let reported = await waitFor { surface.foregroundProcessGroupID != nil }
        XCTAssertTrue(reported, "the terminal never reported its foreground")
        XCTAssertFalse(surface.wantsSecureInput, "echo on read as a password prompt")

        type("secret", into: surface)
        let on = await waitFor { surface.wantsSecureInput }
        XCTAssertTrue(on, "echo off never turned secure input on")

        type("open", into: surface)
        let off = await waitFor { !surface.wantsSecureInput }
        XCTAssertTrue(off, "echo on never turned secure input off")
    }

    @MainActor
    private func type(_ line: String, into surface: GhosttySurface) {
        surface.paste(line)
        surface.submit()
    }
}

private final class ExitSpy: TerminalSurfaceDelegate {
    var exits: [Int32?] = []

    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        exits.append(code)
    }
}
