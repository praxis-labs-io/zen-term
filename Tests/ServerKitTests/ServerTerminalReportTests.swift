import AppKit
import XCTest
import ZenTermTestSupport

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

        await waitUntil("the program's exit to reach the surface", timeout: Self.serverTimeout) { !spy.exits.isEmpty }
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

        await waitUntil("the program's death to reach the surface", timeout: Self.serverTimeout) { !spy.exits.isEmpty }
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

        await waitUntil("the terminal to report the program as its foreground", timeout: Self.serverTimeout) {
            surface.foregroundProcessGroupID == pid_t(pid)
        }
    }

    @MainActor
    func test_echoOffTurnsSecureInputOn_andEchoOnTurnsItOff() async throws {
        let (surface, grid) = try await served(Self.prompt)
        let ready = await awaitLine(grid) { $0 == "READY" }
        XCTAssertNotNil(ready, "\(screen(grid))")
        await waitUntil("the terminal to report its foreground", timeout: Self.serverTimeout) {
            surface.foregroundProcessGroupID != nil
        }
        XCTAssertFalse(surface.wantsSecureInput, "echo on read as a password prompt")

        type("secret", into: surface)
        await waitUntil("echo off to turn secure input on", timeout: Self.serverTimeout) { surface.wantsSecureInput }

        type("open", into: surface)
        await waitUntil("echo on to turn secure input off", timeout: Self.serverTimeout) { !surface.wantsSecureInput }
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
